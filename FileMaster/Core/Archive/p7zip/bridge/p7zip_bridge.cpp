// p7zip_bridge.cpp — 7z/RAR4/RAR5 提取桥接（直接实例化 Handler，绕开 COM 注册）
#include "p7zip_bridge.h"

#include "../CPP/7zip/Archive/IArchive.h"


// 7-Zip 的 CRC 表需显式初始化（原入口文件被裁后无人调用）
extern "C" void fm_crc_init(void);  // C 版：表初始化（见 p7zip_crc.c）

#include "../CPP/Common/Common.h"
#include "../CPP/Common/StringConvert.h"
#include "../CPP/Common/MyCom.h"
#include "../CPP/Common/MyString.h"
#include "../CPP/Windows/FileDir.h"
#include "../CPP/7zip/Common/FileStreams.h"
#include "../CPP/Windows/PropVariant.h"

#include "../CPP/7zip/Archive/7z/7zHandler.h"
#include "../CPP/7zip/Archive/Rar/RarHandler.h"
#include "../CPP/7zip/Archive/Rar/Rar5Handler.h"
#include "../CPP/7zip/Archive/IArchive.h"
#include "../CPP/7zip/Common/FileStreams.h"
#include <vector>
#include <dirent.h>
#include <utility>

#include <string.h>
#include <string>

using namespace NWindows;
using namespace NArchive;

// fork 精简版无 StringConvert 实现：自写 UString → UTF-8
static AString UStringToUtf8(const UString &u)
{
    AString res;
    for (unsigned i = 0; i < u.Len(); i++)
    {
        unsigned c = (unsigned)u[i];
        if (c < 0x80) res += (char)c;
        else if (c < 0x800)
        {
            res += (char)(0xC0 | (c >> 6));
            res += (char)(0x80 | (c & 0x3F));
        }
        else if (c < 0x10000)
        {
            res += (char)(0xE0 | (c >> 12));
            res += (char)(0x80 | ((c >> 6) & 0x3F));
            res += (char)(0x80 | (c & 0x3F));
        }
        else
        {
            res += (char)(0xF0 | (c >> 18));
            res += (char)(0x80 | ((c >> 12) & 0x3F));
            res += (char)(0x80 | ((c >> 6) & 0x3F));
            res += (char)(0x80 | (c & 0x3F));
        }
    }
    return res;
}

// ---------- 轻量打开回调（不接受密码，直接放行） ----------
class CFMOpenCallback : public IArchiveOpenCallback
{
    int _ref = 0;
public:
    STDMETHOD_(ULONG, AddRef)() { return ++_ref; }
    STDMETHOD_(ULONG, Release)() { if (--_ref) return (ULONG)_ref; delete this; return 0; }
    STDMETHOD(QueryInterface)(REFGUID iid, void **outObj)
    {
        // 只认 IUnknown（全零前缀特征）；Open 流程不依赖其他接口
        if (iid.Data1 == 0 && iid.Data2 == 0 && iid.Data3 == 0)
        {
            *outObj = (IUnknown *)this; AddRef(); return S_OK;
        }
        *outObj = NULL; return E_NOINTERFACE;
    }
    STDMETHOD(SetTotal)(const UInt64 *files, const UInt64 *bytes) { return S_OK; }
    STDMETHOD(SetCompleted)(const UInt64 *files, const UInt64 *bytes) { return S_OK; }
};

// ---------- 提取回调：把每个条目写到 outDir 下 ----------
class CFMExtractCallback : public IArchiveExtractCallback
{
    int _ref = 0;
public:
    STDMETHOD_(ULONG, AddRef)() { return ++_ref; }
    STDMETHOD_(ULONG, Release)() { if (--_ref) return (ULONG)_ref; delete this; return 0; }
    STDMETHOD(QueryInterface)(REFGUID iid, void **outObj)
    {
        if (iid.Data1 == 0 && iid.Data2 == 0 && iid.Data3 == 0)
        {
            *outObj = (IUnknown *)this; AddRef(); return S_OK;
        }
        *outObj = NULL; return E_NOINTERFACE;
    }

    std::string _outDir;
    std::string _err;
    UInt64 _total = 0;

    STDMETHOD(SetTotal)(UInt64 size) override { _total = size; return S_OK; }
    STDMETHOD(SetCompleted)(const UInt64 *completeValue) override { return S_OK; }

    STDMETHOD(GetStream)(UInt32 index, ISequentialOutStream **outStream, Int32 askExtractMode) override
    {
        *outStream = NULL;
        if (askExtractMode != NArchive::NExtract::NAskMode::kExtract)
            return S_OK;

        // 取条目路径与目录属性
        UString path;
        {
            NWindows::NCOM::CPropVariant prop;
            if (_archive->GetProperty(index, kpidPath, &prop) != S_OK) { _err = "kpidPath"; return E_FAIL; }
            if (prop.vt == VT_BSTR) path = prop.bstrVal;
            else { _err = "no path"; return E_FAIL; }
        }
        bool isDir = false;
        {
            NWindows::NCOM::CPropVariant prop;
            if (_archive->GetProperty(index, kpidIsDir, &prop) == S_OK)
                isDir = (prop.vt == VT_BOOL && prop.boolVal != VARIANT_FALSE);
        }

        // 安全：拒绝绝对路径与 ..
        if (!path.IsEmpty() && (path[0] == L'/' || path.Find(L"..") >= 0))
        {
            _err = "unsafe path in archive";
            return E_FAIL;
        }

        // 拼 UTF-8 → 文件系统路径（iOS 文件系统是 UTF-8）
        AString utf8 = UStringToUtf8(path);
        std::string full = _outDir + "/" + (const char *)utf8;

        if (isDir)
        {
            NWindows::NFile::NDir::CreateComplexDir(us2fs(GetUnicodeString(full.c_str())));
            return S_OK;
        }
        // 确保父目录存在
        std::string parent = full;
        {
            size_t pos = parent.rfind('/');
            if (pos != std::string::npos)
            {
                parent.resize(pos);
                NWindows::NFile::NDir::CreateComplexDir(us2fs(GetUnicodeString(parent.c_str())));
            }
        }

        COutFileStream *outFileSpec = new COutFileStream;
        CMyComPtr<ISequentialOutStream> outFileSpecStream = outFileSpec;
        if (!outFileSpec->Create(us2fs(GetUnicodeString(full.c_str())), false))
        {
            _err = "create file failed";
            return E_FAIL;
        }
        *outStream = outFileSpecStream.Detach();
        return S_OK;
    }

    STDMETHOD(PrepareOperation)(Int32 askExtractMode) override { return S_OK; }
    STDMETHOD(SetOperationResult)(Int32 opRes) override
    {
        if (opRes != NArchive::NExtract::NOperationResult::kOK)
        {
            char b[64]; snprintf(b, sizeof(b), "extract op failed, opRes=%d", (int)opRes);
            _err = b;
        }
        return S_OK;
    }

    IInArchive *_archive = NULL;
};

// ---------- 格式选择与打开 ----------
enum ArcKind { k7z, kRar, kRar5, kUnknown };

static ArcKind detectKind(const char *path)
{
    std::string p = path;
    for (auto &c : p) c = (char)tolower((unsigned char)c);
    if (p.size() > 4 && p.rfind(".7z") == p.size() - 3) return k7z;
    if (p.size() > 5 && p.rfind(".rar5") == p.size() - 5) return kRar5;
    if (p.size() > 4 && p.rfind(".rar") == p.size() - 4) return kRar5; // RAR5 优先尝试
    return kUnknown;
}

static HRESULT openByKind(const char *path, ArcKind kind, IInArchive **out, CMyComPtr<IInStream> &streamHolder)
{
    CMyComPtr<IInArchive> archive;
    switch (kind)
    {
    case k7z:
        archive = (IInArchive *)new NArchive::N7z::CHandler();
        break;
    case kRar:
        archive = (IInArchive *)new NArchive::NRar::CHandler();
        break;
    case kRar5:
        archive = (IInArchive *)new NArchive::NRar5::CHandler();
        break;
    default:
        return E_NOTIMPL;
    }

    CInFileStream *fileSpec = new CInFileStream;
    CMyComPtr<IInStream> stream = fileSpec;
    bool opened = fileSpec->Open(us2fs(GetUnicodeString(path)));
    if (!opened)
        return E_FAIL;

    const UInt64 maxCheck = 1 << 22;
    CFMOpenCallback *openCbSpec = new CFMOpenCallback;
    CMyComPtr<IArchiveOpenCallback> openCb = openCbSpec;

    stream->Seek(0, STREAM_SEEK_SET, NULL); // 流位置归零（不依赖调用方状态）
    HRESULT hrOpen = archive->Open(stream, &maxCheck, NULL);
    RINOK(hrOpen);
    *out = archive.Detach();
    streamHolder = stream;
    return S_OK;
}

// CLSID 占位（ArchiveExports 的注册表用；桥接不调用 CreateArchiver）
GUID CLSID_CArchiveHandler = { 0x23170F69, 0x40C1, 0x278A, { 0, 0, 0, 0, 0, 0, 0, 0 } };

// ---------- 导出实现 ----------
static int fail(char *errMsg, int errLen, const char *msg)
{
    if (errMsg && errLen > 0)
    {
        strncpy(errMsg, msg, errLen - 1);
        errMsg[errLen - 1] = 0;
    }
    return 1;
}

int fm_arc_count(const char *archivePath, char *errMsg, int errLen)
{
    try
    {
        ArcKind kind = detectKind(archivePath);
        if (kind == kUnknown) return fail(errMsg, errLen, "unknown archive type");
        CMyComPtr<IInArchive> archive;
        CMyComPtr<IInStream> stream;
        if (openByKind(archivePath, kind, &archive, stream) != S_OK)
            return fail(errMsg, errLen, "open failed");
        UInt32 num = 0;
        if (archive->GetNumberOfItems(&num) != S_OK)
            return fail(errMsg, errLen, "GetNumberOfItems failed");
        return (int)num;
    }
    catch (...) { return fail(errMsg, errLen, "exception"); }
}

int fm_arc_extract(const char *archivePath, const char *outDir,
                   char *errMsg, int errLen)
{
    try
    {
        fm_crc_init();
        { extern unsigned g_NumCodecs; fprintf(stderr, "[fm] registered codecs=%u\n", (unsigned)g_NumCodecs); }
        ArcKind kind = detectKind(archivePath);
        if (kind == kUnknown) return fail(errMsg, errLen, "unknown archive type");

        CMyComPtr<IInArchive> archive;
        CMyComPtr<IInStream> stream;
        HRESULT hr = openByKind(archivePath, kind, &archive, stream);
        if (hr != S_OK)
        {
            char buf[128];
            snprintf(buf, sizeof(buf), "open failed hr=0x%08lx", (unsigned long)hr);
            return fail(errMsg, errLen, buf);
        }

        UInt32 numItems = 0;
        archive->GetNumberOfItems(&numItems);

        CFMExtractCallback *cbSpec = new CFMExtractCallback;
        cbSpec->_outDir = outDir;
        cbSpec->_archive = archive;
        CMyComPtr<IArchiveExtractCallback> cb = cbSpec;

        // 全部提取
        hr = archive->Extract(NULL, (UInt32)(-1), 0, cb);
        if (hr != S_OK || !cbSpec->_err.empty())
        {
            std::string msg = "extract failed";
            if (!cbSpec->_err.empty()) msg += ": " + cbSpec->_err;
            return fail(errMsg, errLen, msg.c_str());
        }
        return 0;
    }
    catch (...) { return fail(errMsg, errLen, "exception"); }
}

// ================= 7z 压缩 =================
#include "../CPP/7zip/Archive/IArchive.h"

class CFMUpdateCallback :
    public IArchiveUpdateCallback,
    public CMyUnknownImp
{
    int _ref = 0;
public:
    // (相对路径, 绝对路径)
    std::vector<std::pair<std::string, std::string>> _files;
    std::string _err;

    STDMETHOD_(ULONG, AddRef)() { return ++_ref; }
    STDMETHOD_(ULONG, Release)() { if (--_ref) return (ULONG)_ref; delete this; return 0; }
    STDMETHOD(QueryInterface)(REFGUID iid, void **outObj)
    {
        if (iid.Data1 == 0 && iid.Data2 == 0 && iid.Data3 == 0)
        {
            *outObj = (IUnknown *)this; AddRef(); return S_OK;
        }
        *outObj = NULL; return E_NOINTERFACE;
    }

    STDMETHOD(SetTotal)(UInt64 /*size*/) override { return S_OK; }
    STDMETHOD(SetCompleted)(const UInt64 * /*completeValue*/) override { return S_OK; }

    STDMETHOD(GetUpdateItemInfo)(UInt32 index, Int32 *newData, Int32 *newProps, UInt32 *indexInArchive) override
    {
        if (newData) *newData = 1;
        if (newProps) *newProps = 1;
        if (indexInArchive) *indexInArchive = (UInt32)(-1);
        return S_OK;
    }

    STDMETHOD(GetProperty)(UInt32 index, PROPID propID, PROPVARIANT *value) override
    {
        NWindows::NCOM::CPropVariant prop;
        if ((size_t)index < _files.size())
        {
            const std::string &rel = _files[index].first;
            switch (propID)
            {
            case kpidPath:
            {
                // UTF-8 → UString（逐字节扩宽，兼容 ASCII；中文路径按 UTF-8 字节→UCS2）
                UString u;
                for (size_t i = 0; i < rel.size(); i++)
                {
                    unsigned char c = (unsigned char)rel[i];
                    if (c < 0x80) u += (wchar_t)c;
                    else if ((c & 0xE0) == 0xC0 && i + 1 < rel.size())
                    {
                        unsigned cp = ((c & 0x1F) << 6) | ((unsigned char)rel[i + 1] & 0x3F);
                        u += (wchar_t)cp; i++;
                    }
                    else if ((c & 0xF0) == 0xE0 && i + 2 < rel.size())
                    {
                        unsigned cp = ((c & 0x0F) << 12) | (((unsigned char)rel[i + 1] & 0x3F) << 6) | ((unsigned char)rel[i + 2] & 0x3F);
                        u += (wchar_t)cp; i += 2;
                    }
                    else { u += (wchar_t)c; }
                }
                prop = u;
                break;
            }
            case kpidIsDir:
            {
                struct stat st;
                if (stat(_files[index].second.c_str(), &st) == 0 && S_ISDIR(st.st_mode))
                    prop = true;
                else
                    prop = false;
                break;
            }
            case kpidSize:
            {
                struct stat st;
                if (stat(_files[index].second.c_str(), &st) == 0 && !S_ISDIR(st.st_mode))
                    prop = (UInt64)st.st_size;
                break;
            }
            case kpidAttrib:
            {
                struct stat st;
                if (stat(_files[index].second.c_str(), &st) == 0)
                    prop = (UInt32)(S_ISDIR(st.st_mode) ? 0x10 : 0x20);
                break;
            }
            case kpidMTime:
            {
                struct stat st;
                if (stat(_files[index].second.c_str(), &st) == 0)
                {
                    // time_t → FILETIME（100ns，1601 起）
                    UInt64 ft64 = (UInt64)st.st_mtim.tv_sec * 10000000ULL + 116444736000000000ULL;
                    FILETIME ft;
                    ft.dwLowDateTime = (UInt32)ft64;
                    ft.dwHighDateTime = (UInt32)(ft64 >> 32);
                    prop = ft;   // CPropVariant(const FILETIME&) → VT_FILETIME
                }
                break;
            }
            default: break;
            }
        }
        prop.Detach(value);
        return S_OK;
    }

    STDMETHOD(GetStream)(UInt32 index, ISequentialInStream **inStream) override
    {
        *inStream = NULL;
        if ((size_t)index >= _files.size()) return E_FAIL;
        struct stat st;
        if (stat(_files[index].second.c_str(), &st) != 0 || S_ISDIR(st.st_mode))
            return S_OK; // 目录：无流
        CInFileStream *spec = new CInFileStream;
        CMyComPtr<ISequentialInStream> s = spec;
        if (!spec->Open(us2fs(GetUnicodeString(_files[index].second.c_str()))))
        {
            _err = "open input failed";
            return E_FAIL;
        }
        *inStream = s.Detach();
        return S_OK;
    }

    STDMETHOD(SetOperationResult)(Int32 opRes) override
    {
        if (opRes != 0) { char b[64]; snprintf(b, sizeof(b), "update op failed, res=%d", (int)opRes); _err = b; }
        return S_OK;
    }

    // IArchiveUpdateCallback2（无卷）：不实现
};

// 递归收集：目录 → 保留目录名作为根；文件 → 直接
static void collectFiles(const std::string &absPath, const std::string &relRoot,
                         std::vector<std::pair<std::string, std::string>> &out)
{
    struct stat st;
    if (stat(absPath.c_str(), &st) != 0) return;
    if (S_ISDIR(st.st_mode))
    {
        out.push_back({relRoot, absPath});  // 目录条目（不带尾斜杠）
        // 子项
        DIR *d = opendir(absPath.c_str());
        if (!d) return;
        struct dirent *e;
        while ((e = readdir(d)) != NULL)
        {
            std::string n = e->d_name;
            if (n == "." || n == "..") continue;
            collectFiles(absPath + "/" + n, relRoot + "/" + n, out);
        }
        closedir(d);
    }
    else
    {
        out.push_back({relRoot, absPath});
    }
}

int fm_arc_compress(const char *const *paths, int count, const char *outPath,
                    char *errMsg, int errLen)
{
    try
    {
        fm_crc_init();
        CFMUpdateCallback *cbSpec = new CFMUpdateCallback;
        for (int i = 0; i < count; i++)
        {
            std::string abs = paths[i];
            while (abs.size() > 1 && abs[abs.size() - 1] == '/') abs.resize(abs.size() - 1);
            std::string base = abs.substr(abs.rfind('/') + 1);
            collectFiles(abs, base, cbSpec->_files);
        }

        COutFileStream *outSpec = new COutFileStream;
        CMyComPtr<IOutStream> outStream = outSpec;
        if (!outSpec->Create(us2fs(GetUnicodeString(outPath)), false))
            return fail(errMsg, errLen, "create output failed");

        CMyComPtr<IOutArchive> outArc = (IOutArchive *)new NArchive::N7z::CHandler();
        HRESULT hr = outArc->UpdateItems(outStream, (UInt32)cbSpec->_files.size(), cbSpec);
        if (hr != S_OK || !cbSpec->_err.empty())
        {
            char hb[64]; snprintf(hb, sizeof(hb), "compress failed hr=0x%08lx", (unsigned long)hr);
            std::string msg = hb;
            if (!cbSpec->_err.empty()) msg += ": " + cbSpec->_err;
            return fail(errMsg, errLen, msg.c_str());
        }
        return 0;
    }
    catch (...) { return fail(errMsg, errLen, "exception"); }
}
