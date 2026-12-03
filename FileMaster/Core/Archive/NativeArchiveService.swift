import Foundation

/// 7z / RAR4 / RAR5 解压（p7zip C++ 解码子集，经 C 桥接）
/// - 7z：LZMA/LZMA2/PPMd/BZip2/BCJ 系 + encoded header（本机 g++ 逐字节验证）
/// - RAR5/RAR4：store 与 LZ 方法；PPMd 方法暂不支持；加密归档不支持
/// - RAR5 LZ 端到端样本缺失（无 rar 生成器），以容器解析与 store 路径验证
enum NativeArchiveService {
    static func canHandle(_ item: FileItem) -> Bool {
        let e = item.url.pathExtension.lowercased()
        return e == "7z" || e == "rar"
    }

    static func extract(_ item: FileItem, into dir: URL) throws -> URL {
        let ext = item.url.pathExtension.lowercased()
        var base = item.url.deletingPathExtension().lastPathComponent
        if base.isEmpty { base = "extracted" }
        let dest = FileOperations.uniqueDestination(
            for: URL(fileURLWithPath: base), in: dir)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: false)

        var errMsg = [CChar](repeating: 0, count: 1024)
        let rc = item.path.withCString { arcPath -> Int32 in
            dest.path.withCString { outPath -> Int32 in
                fm_arc_extract(arcPath, outPath, &errMsg, 1024)
            }
        }
        if rc != 0 {
            let msg = String(cString: errMsg)
            try? FileManager.default.removeItem(at: dest)
            throw FileOpError.invalidName("解压失败：\(msg)")
        }
        return dest
    }

    /// 条目计数（快速校验）
    static func count(_ item: FileItem) -> Int {
        var errMsg = [CChar](repeating: 0, count: 1024)
        return Int(item.path.withCString { arcPath -> Int32 in
            fm_arc_count(arcPath, &errMsg, 1024)
        })
    }
}
