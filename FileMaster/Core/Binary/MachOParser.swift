import Foundation
import Darwin

// MARK: - Mach-O 解析（IPA 编辑的地基）

enum MachOError: Error {
    case badMagic
    case truncated
}

struct MachOInfo {
    struct Segment {
        let name: String
        let vmaddr: UInt64
        let vmsize: UInt64
        let fileoff: UInt64
        let filesize: UInt64
        let sections: [Section]
    }

    struct Section {
        let name: String
        let segment: String
        let addr: UInt64
        let size: UInt64
    }

    let isFat: Bool
    let fatArches: [(cputype: String, offset: Int, size: Int)]
    let magic: UInt32
    let cputype: UInt32
    let cpusubtype: UInt32
    let filetype: UInt32
    let flags: UInt32
    let ncmds: Int
    let segments: [Segment]
    let dylibs: [String]
    let uuid: String?
    let minOSVersion: String?
    let hasCodeSignature: Bool
    let entitlementsXML: Data?
    let objcClassNames: [String]
    let objcMethodNames: [String]
    let signatureSlots: [(name: String, offset: Int, size: Int)]
    let cryptid: Int

    /// LC_ENCRYPTION_INFO 的 cryptid：0=未加密，1=FairPlay
    var cryptidText: String {
        switch cryptid {
        case 0: return "未加密"
        case 1: return "FairPlay 加密"
        default: return "cryptid=\(cryptid)"
        }
    }

    var filetypeText: String {
        switch filetype {
        case 2: return "可执行文件 (MH_EXECUTE)"
        case 6: return "动态库 (MH_DYLIB)"
        case 8: return "可重定位 (MH_OBJECT)"
        case 7: return "核心转储/其余"
        default: return "type \(filetype)"
        }
    }

    var cputypeText: String {
        switch cputype {
        case 0x0100000C: return "arm64e"
        case 0x01000007: return "x86_64"
        case 12: return "arm"
        case 7: return "i386"
        default: return "cputype \(cputype)"
        }
    }
}

enum MachOParser {
    // MARK: 字节读取

    static func le32(_ d: Data, _ o: Int) -> UInt32 {
        guard o >= 0, o + 4 <= d.count else { return 0 }
        let s = d.startIndex + o
        return UInt32(d[s]) | (UInt32(d[s + 1]) << 8)
            | (UInt32(d[s + 2]) << 16) | (UInt32(d[s + 3]) << 24)
    }

    static func be32(_ d: Data, _ o: Int) -> UInt32 {
        guard o >= 0, o + 4 <= d.count else { return 0 }
        let s = d.startIndex + o
        return (UInt32(d[s]) << 24) | (UInt32(d[s + 1]) << 16)
            | (UInt32(d[s + 2]) << 8) | UInt32(d[s + 3])
    }

    static func le64(_ d: Data, _ o: Int) -> UInt64 {
        guard o >= 0, o + 8 <= d.count else { return 0 }
        var v: UInt64 = 0
        for i in 0..<8 {
            v |= UInt64(d[d.startIndex + o + i]) << (8 * i)
        }
        return v
    }

    static func cstr(_ d: Data, _ o: Int, max: Int = 256) -> String {
        guard o >= 0, o < d.count else { return "" }
        var bytes: [UInt8] = []
        let limit = min(o + max, d.count)
        var i = o
        while i < limit {
            let b = d[d.startIndex + i]
            if b == 0 { break }
            bytes.append(b)
            i += 1
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    // MARK: 快速判定

    static func looksLikeMachO(_ url: URL) -> Bool {
        guard let d = try? Data(contentsOf: url, options: [.alwaysMapped]) else { return false }
        guard d.count >= 4 else { return false }
        let m = le32(d, 0)
        return m == 0xfeedfacf || m == 0xfeedface || m == 0xbebafeca
    }

    // MARK: 解析

    static func parse(_ data: Data) throws -> MachOInfo {
        let first = le32(data, 0)
        if first == 0xbebafeca { // FAT（文件内为大端 0xcafebabe）
            let n = Int(be32(data, 4))
            guard n > 0, data.count >= 8 + n * 20 else { throw MachOError.truncated }
            var archs: [(String, Int, Int)] = []
            for i in 0..<n {
                let base = 8 + i * 20
                let ct = be32(data, base)
                let off = Int(be32(data, base + 8))
                let size = Int(be32(data, base + 12))
                archs.append((cpuName(ct), off, size))
            }
            // 解析第一个 arch 的 thin 内容
            let off = archs[0].1, size = archs[0].2
            guard off + size <= data.count else { throw MachOError.truncated }
            var info = try parseThin(data.subdata(in: off..<(off + size)))
            return MachOInfo(
                isFat: true, fatArches: archs,
                magic: info.magic, cputype: info.cputype, cpusubtype: info.cpusubtype,
                filetype: info.filetype, flags: info.flags, ncmds: info.ncmds,
                segments: info.segments, dylibs: info.dylibs,
                uuid: info.uuid, minOSVersion: info.minOSVersion,
                hasCodeSignature: info.hasCodeSignature,
                entitlementsXML: info.entitlementsXML,
                objcClassNames: info.objcClassNames,
                objcMethodNames: info.objcMethodNames,
                signatureSlots: info.signatureSlots,
                cryptid: info.cryptid)
        }
        guard first == 0xfeedfacf || first == 0xfeedface else { throw MachOError.badMagic }
        return try parseThin(data)
    }

    static func parse(_ url: URL) throws -> MachOInfo {
        try parse(try Data(contentsOf: url, options: [.alwaysMapped]))
    }

    static func parseThin(_ data: Data) throws -> MachOInfo {
        let is64 = le32(data, 0) == 0xfeedfacf
        let headerSize = is64 ? 32 : 28
        let cputype = le32(data, 4)
        let cpusubtype = le32(data, 8)
        let filetype = le32(data, 12)
        let flags = le32(data, is64 ? 24 : 20)
        let ncmds = Int(le32(data, 16))

        var segments: [MachOInfo.Segment] = []
        var dylibs: [String] = []
        var uuid: String?
        var minOS: String?
        var hasSig = false
        var entitlements: Data?
        var objcClassNameData: (offset: Int, size: Int)?
        var objcMethodData: (offset: Int, size: Int)?
        var sigSlots: [(name: String, offset: Int, size: Int)] = []
        var cryptid: Int = 0

        var off = headerSize
        for _ in 0..<ncmds {
            guard off + 8 <= data.count else { break }
            let cmd = le32(data, off)
            let cmdsize = Int(le32(data, off + 4))
            guard cmdsize >= 8, off + cmdsize <= data.count else { break }
            let cmdNorm = cmd & 0x7fff_ffff

            switch cmdNorm {
            case 0x1, 0x19: // LC_SEGMENT / LC_SEGMENT_64
                let seg64 = cmdNorm == 0x19
                let segname = cstr(data, off + 8, max: 16)
                var secs: [MachOInfo.Section] = []
                if seg64 {
                    let vmaddr = le64(data, off + 24)
                    let vmsize = le64(data, off + 32)
                    let fileoff = le64(data, off + 40)
                    let filesize = le64(data, off + 48)
                    let nsects = Int(le32(data, off + 64))
                    var so = off + 72
                    for _ in 0..<nsects where so + 80 <= off + cmdsize {
                        let sname = cstr(data, so, max: 16)
                        let ssize = le64(data, so + 40)
                        let sfileOff = Int(le32(data, so + 48))
                        secs.append(MachOInfo.Section(
                            name: sname,
                            segment: segname,
                            addr: le64(data, so + 32),
                            size: ssize))
                        if segname == "__TEXT" {
                            if sname == "__objc_classname" {
                                objcClassNameData = (sfileOff, Int(ssize))
                            } else if sname == "__objc_methname" {
                                objcMethodData = (sfileOff, Int(ssize))
                            }
                        }
                        so += 80
                    }
                    segments.append(MachOInfo.Segment(
                        name: segname, vmaddr: vmaddr, vmsize: vmsize,
                        fileoff: fileoff, filesize: filesize, sections: secs))
                } else {
                    let vmaddr = UInt64(le32(data, off + 24))
                    let vmsize = UInt64(le32(data, off + 28))
                    let fileoff = UInt64(le32(data, off + 32))
                    let filesize = UInt64(le32(data, off + 36))
                    let nsects = Int(le32(data, off + 40))
                    var so = off + 48
                    for _ in 0..<nsects where so + 68 <= off + cmdsize {
                        secs.append(MachOInfo.Section(
                            name: cstr(data, so, max: 16),
                            segment: segname,
                            addr: UInt64(le32(data, so + 32)),
                            size: UInt64(le32(data, so + 36))))
                        so += 68
                    }
                    segments.append(MachOInfo.Segment(
                        name: segname, vmaddr: vmaddr, vmsize: vmsize,
                        fileoff: fileoff, filesize: filesize, sections: secs))
                }
            case 0xc, 0x18, 0x1f: // LC_LOAD_DYLIB / WEAK / REEXPORT
                let nameoff = Int(le32(data, off + 8))
                if nameoff > 0, nameoff < cmdsize {
                    dylibs.append(cstr(data, off + nameoff))
                }
            case 0x1d: // LC_CODE_SIGNATURE
                hasSig = true
                let dataoff = Int(le32(data, off + 8))
                entitlements = extractEntitlements(data, blobOffset: dataoff)
                sigSlots = signatureSlotList(data, blobOffset: dataoff)
            case 0x1b: // LC_UUID
                if off + 24 <= data.count {
                    var hex: [String] = []
                    for i in 0..<16 {
                        hex.append(String(format: "%02x", data[data.startIndex + off + 8 + i]))
                    }
                    let raw = hex.joined()
                    uuid = "\(raw.prefix(8))-\(raw.dropFirst(8).prefix(4))-\(raw.dropFirst(12).prefix(4))-\(raw.dropFirst(16).prefix(4))-\(raw.dropFirst(20))"
                }
            case 0x21, 0x2C: // LC_ENCRYPTION_INFO / LC_ENCRYPTION_INFO_64
                cryptid = Int(le32(data, off + 16))
            case 0x25: // LC_VERSION_MIN_IPHONEOS
                if minOS == nil { minOS = versionString(le32(data, off + 8)) }
            case 0x32: // LC_BUILD_VERSION
                if minOS == nil { minOS = versionString(le32(data, off + 12)) }
            default:
                break
            }
            off += cmdsize
        }

        return MachOInfo(
            isFat: false, fatArches: [],
            magic: le32(data, 0), cputype: cputype, cpusubtype: cpusubtype,
            filetype: filetype, flags: flags, ncmds: ncmds,
            segments: segments, dylibs: dylibs,
            uuid: uuid, minOSVersion: minOS,
            hasCodeSignature: hasSig,
            entitlementsXML: entitlements,
            objcClassNames: objcClassNameData.flatMap { cstringList(data, at: $0.offset, size: $0.size, limit: 800) } ?? [],
            objcMethodNames: objcMethodData.flatMap { cstringList(data, at: $0.offset, size: $0.size, limit: 800) } ?? [],
            signatureSlots: sigSlots,
            cryptid: cryptid)
    }

    /// 从 section 数据区切出 NUL 分隔字符串列表
    static func cstringList(_ data: Data, at offset: Int, size: Int, limit: Int) -> [String] {
        guard offset > 0, offset + min(size, data.count) <= data.count, size > 0 else { return [] }
        var out: [String] = []
        var start = offset
        let end = min(offset + size, data.count)
        var i = offset
        while i < end, out.count < limit {
            if data[data.startIndex + i] == 0 {
                if i > start {
                    let s = cstr(data, start, max: i - start)
                    if !s.isEmpty { out.append(s) }
                }
                start = i + 1
            }
            i += 1
        }
        return out
    }

    /// SuperBlob 槽位列表
    static func signatureSlotList(_ data: Data, blobOffset: Int) -> [(name: String, offset: Int, size: Int)] {
        guard be32(data, blobOffset) == 0xfade0cc0 else { return [] }
        let count = Int(be32(data, blobOffset + 8))
        guard count > 0, count <= 32 else { return [] }
        var out: [(String, Int, Int)] = []
        for i in 0..<count {
            let type = be32(data, blobOffset + 12 + i * 8)
            let slotOff = Int(be32(data, blobOffset + 12 + i * 8 + 4))
            let size = Int(be32(data, blobOffset + slotOff + 4))
            let name: String
            switch type {
            case 0: name = "CodeDirectory"
            case 2: name = "Requirements"
            case 4: name = "Info.plist"
            case 5: name = "Entitlements (XML)"
            case 7: name = "Entitlements (DER)"
            case 0x10000: name = "CMS 签名（证书链）"
            default: name = "槽 \(type)"
            }
            out.append((name, slotOff, size))
        }
        return out
    }

    // MARK: 代码签名 → entitlements

    /// CSSLOT_ENTITLEMENTS = 5（XML 格式）；新工具链可能只有 DER slot，此处尽力提取
    static func extractEntitlements(_ data: Data, blobOffset: Int) -> Data? {
        guard be32(data, blobOffset) == 0xfade0cc0 else { return nil }
        let count = Int(be32(data, blobOffset + 8))
        guard count > 0, count < 64 else { return nil }
        for i in 0..<count {
            let base = blobOffset + 12 + i * 8
            let type = be32(data, base)
            let slotOff = Int(be32(data, base + 4))
            guard type == 5 else { continue } // entitlements（XML）
            let eOff = blobOffset + slotOff
            guard be32(data, eOff) == 0xfade7171 else { continue }
            let len = Int(be32(data, eOff + 4))
            guard len > 8, eOff + 8 + (len - 8) <= data.count else { continue }
            return data.subdata(in: (eOff + 8)..<(eOff + len))
        }
        return nil
    }

    static func versionString(_ v: UInt32) -> String {
        String(format: "%d.%d.%d", (v >> 16) & 0xFFFF, (v >> 8) & 0xFF, v & 0xFF)
    }

    static func cpuName(_ cputype: UInt32) -> String {
        switch cputype {
        case 0x0100000C: return "arm64e"
        case 0x01000007: return "x86_64"
        case 12: return "arm"
        case 7: return "i386"
        default: return "cputype \(cputype)"
        }
    }
}
