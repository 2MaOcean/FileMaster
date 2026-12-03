import Foundation
import Compression
import ZIPFoundation

// MARK: - CRC32

enum Crc32 {
    static let table: [UInt32] = {
        (0..<256).map { i -> UInt32 in
            var c = UInt32(i)
            for _ in 0..<8 {
                c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
            }
            return c
        }
    }()

    static func checksum(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for b in data {
            crc = table[Int((crc ^ UInt32(b)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFFFFFF
    }
}

// MARK: - Gzip（raw deflate 流式）

enum GzipError: Error {
    case initFailed
    case streamFailed(Int)
    case badHeader
    case empty
}

enum Gzip {
    private static let chunkSize = 1 << 18

    /// raw deflate 解码（COMPRESSION_ZLIB 即 raw deflate，无 zlib 头）
    static func inflate(_ input: Data, sizeHint: Int = 0) throws -> Data {
        var stream = compression_stream(
            dst_ptr: UnsafeMutablePointer<UInt8>(bitPattern: 0)!,
            dst_size: 0,
            src_ptr: UnsafePointer<UInt8>(bitPattern: 0)!,
            src_size: 0,
            state: nil)
        guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            throw GzipError.initFailed
        }
        defer { compression_stream_destroy(&stream) }
        return try process(stream: &stream, input: input, encode: false, sizeHint: sizeHint)
    }

    /// raw deflate 压缩
    static func deflate(_ input: Data) throws -> Data {
        var stream = compression_stream(
            dst_ptr: UnsafeMutablePointer<UInt8>(bitPattern: 0)!,
            dst_size: 0,
            src_ptr: UnsafePointer<UInt8>(bitPattern: 0)!,
            src_size: 0,
            state: nil)
        guard compression_stream_init(&stream, COMPRESSION_STREAM_ENCODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            throw GzipError.initFailed
        }
        defer { compression_stream_destroy(&stream) }
        return try process(stream: &stream, input: input, encode: true, sizeHint: input.count / 2)
    }

    private static func process(stream: inout compression_stream, input: Data, encode: Bool, sizeHint: Int) throws -> Data {
        var output = Data()
        output.reserveCapacity(encode ? input.count / 2 : max(sizeHint, input.count * 4))
        let dstBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
        defer { dstBuffer.deallocate() }

        _ = encode // 参数仅用于语义提示，流方向已由 init 决定

        return try input.withUnsafeBytes { (srcRaw: UnsafeRawBufferPointer) -> Data in
            guard let srcBase = srcRaw.bindMemory(to: UInt8.self).baseAddress else {
                return Data()
            }
            var srcPtr = srcBase
            var srcRemaining = input.count
            stream.src_size = 0
            while true {
                if stream.src_size == 0 && srcRemaining > 0 {
                    let n = min(srcRemaining, chunkSize)
                    stream.src_ptr = srcPtr
                    stream.src_size = n
                    srcPtr += n
                    srcRemaining -= n
                }
                // encode：src 喂完后 src_size=0 + FINALIZE 会 flush 并返回 END
                // decode：src 耗尽仍无产出/END 视为输入截断，抛错防死循环
                stream.dst_ptr = dstBuffer
                stream.dst_size = chunkSize
                let status = compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                switch status {
                case COMPRESSION_STATUS_OK, COMPRESSION_STATUS_END:
                    let produced = chunkSize - stream.dst_size
                    if produced > 0 { output.append(dstBuffer, count: produced) }
                    if status == COMPRESSION_STATUS_END {
                        return output
                    }
                    if produced == 0 && stream.src_size == 0 && srcRemaining == 0 && !encode {
                        throw GzipError.streamFailed(-2) // 输入提前截断
                    }
                default:
                    throw GzipError.streamFailed(Int(status.rawValue))
                }
            }
            return output
        }
    }

    /// gzip 容器打包
    static func gzipCompress(_ input: Data) throws -> Data {
        var out = Data([0x1F, 0x8B, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xFF])
        out.append(try deflate(input))
        var crc = Crc32.checksum(input).littleEndian
        withUnsafeBytes(of: &crc) { out.append(contentsOf: $0) }
        var isize = UInt32(truncatingIfNeeded: input.count).littleEndian
        withUnsafeBytes(of: &isize) { out.append(contentsOf: $0) }
        return out
    }

    /// gzip 容器解包（支持 FEXTRA/FNAME/FCOMMENT/FHCRC 头部字段）
    static func gunzip(_ input: Data) throws -> Data {
        guard input.count > 18,
              input[input.startIndex] == 0x1F,
              input[input.startIndex + 1] == 0x8B,
              input[input.startIndex + 2] == 0x08 else {
            throw GzipError.badHeader
        }
        let flg = input[input.startIndex + 3]
        var offset = 10
        if flg & 0x04 != 0 { // FEXTRA
            guard offset + 2 <= input.count else { throw GzipError.badHeader }
            let xlen = Int(input[input.startIndex + offset]) | (Int(input[input.startIndex + offset + 1]) << 8)
            offset += 2 + xlen
        }
        if flg & 0x08 != 0 { // FNAME
            while offset < input.count && input[input.startIndex + offset] != 0 { offset += 1 }
            offset += 1
        }
        if flg & 0x10 != 0 { // FCOMMENT
            while offset < input.count && input[input.startIndex + offset] != 0 { offset += 1 }
            offset += 1
        }
        if flg & 0x02 != 0 { offset += 2 } // FHCRC
        guard offset < input.count else { throw GzipError.badHeader }
        return try inflate(input.subdata(in: (input.startIndex + offset)..<input.endIndex))
    }
}

// MARK: - Tar

enum TarError: Error {
    case badHeader
}

enum Tar {
    struct Entry {
        let name: String
        let typeflag: UInt8
        let size: Int
        let mode: Int
        let dataOffset: Int
    }

    private static func field(_ block: Data, _ offset: Int, _ length: Int) -> String {
        let start = block.startIndex + offset
        let sub = block.subdata(in: start..<(start + length))
        return String(data: sub, encoding: .utf8)?
            .trimmingCharacters(in: ["\0", " "]) ?? ""
    }

    private static func isZeroBlock(_ block: Data) -> Bool {
        block.allSatisfy { $0 == 0 }
    }

    private static func paxPath(from data: Data) -> String? {
        guard let s = String(data: data, encoding: .utf8) else { return nil }
        for line in s.split(separator: "\n") {
            if let range = line.range(of: " path=") {
                return String(line[range.upperBound...])
            }
        }
        return nil
    }

    static func readEntries(_ data: Data) throws -> [Entry] {
        var entries: [Entry] = []
        var pendingLongName: String?
        var pendingPaxPath: String?
        var offset = 0

        while offset + 512 <= data.count {
            let block = data.subdata(in: offset..<(offset + 512))
            if isZeroBlock(block) { break }

            guard let size = Int(field(block, 124, 12), radix: 8),
                  let mode = Int(field(block, 100, 8), radix: 8) else {
                throw TarError.badHeader
            }
            let typeflag = block[block.startIndex + 156]
            let dataSize = ((size + 511) / 512) * 512
            let dataStart = offset + 512
            guard dataStart + dataSize <= data.count else { throw TarError.badHeader }

            switch typeflag {
            case UInt8(ascii: "L"): // GNU 长文件名
                pendingLongName = String(data: data.subdata(in: dataStart..<(dataStart + size)), encoding: .utf8)?
                    .trimmingCharacters(in: ["\0"])
                offset = dataStart + dataSize
                continue
            case UInt8(ascii: "x"), UInt8(ascii: "g"): // PAX 头
                pendingPaxPath = paxPath(from: data.subdata(in: dataStart..<(dataStart + size)))
                offset = dataStart + dataSize
                continue
            default:
                break
            }

            var realName = field(block, 0, 100)
            if let l = pendingLongName { realName = l; pendingLongName = nil }
            if let p = pendingPaxPath { realName = p; pendingPaxPath = nil }
            let prefix = field(block, 345, 155)
            if !prefix.isEmpty && realName != prefix + "/" + realName {
                realName = prefix + "/" + realName
            }

            entries.append(Entry(name: realName, typeflag: typeflag,
                                 size: size, mode: mode, dataOffset: dataStart))
            offset = dataStart + dataSize
        }
        return entries
    }

    /// 解包到目录，返回处理条目数；符号链接/设备文件跳过
    static func unpack(data: Data, to dir: URL) throws -> Int {
        let fm = FileManager.default
        var created = 0
        for e in try readEntries(data) {
            let comps = e.name.split(separator: "/")
                .map(String.init)
                .filter { $0 != "." && $0 != ".." }
            guard !comps.isEmpty else { continue }
            let rel = comps.joined(separator: "/")
            // 路径穿越防护（dir 为 "/" 时特殊处理）
            let basePrefix = dir.path == "/" ? "/" : dir.path + "/"
            let destPath = dir.path == "/" ? "/" + rel : dir.path + "/" + rel
            guard destPath.hasPrefix(basePrefix) else { continue }
            let target = URL(fileURLWithPath: destPath)

            switch e.typeflag {
            case UInt8(ascii: "5"):
                try fm.createDirectory(at: target, withIntermediateDirectories: true)
                created += 1
            case 0, UInt8(ascii: "0"), UInt8(ascii: "7"):
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                let fileData = data.subdata(in: e.dataOffset..<(e.dataOffset + e.size))
                try fileData.write(to: target, options: .atomic)
                let perm = (e.mode & 0o777) == 0 ? 0o644 : (e.mode & 0o777)
                try? fm.setAttributes([.posixPermissions: perm], ofItemAtPath: target.path)
                created += 1
            default:
                continue // 符号链接、设备等：核心版跳过
            }
        }
        return created
    }

    /// 打包为 tar 数据（目录递归；超长名用 GNU 'L' 条目）
    static func pack(files: [URL]) throws -> Data {
        var out = Data()
        let fm = FileManager.default

        func octalField(_ value: Int, length: Int) -> Data {
            var s = String(value, radix: 8)
            while s.count < length - 1 { s = "0" + s }
            s += "\0"
            return Data(s.utf8)
        }

        func appendHeader(name: String, size: Int, mode: Int, typeflag: UInt8) {
            let nameBytes = Array(name.utf8)
            var h = Data(count: 512)
            if nameBytes.count > 100 {
                // GNU 长名条目
                var longEntry = Data(count: 512)
                let marker = Array("././@LongLink".utf8)
                longEntry.replaceSubrange(0..<marker.count, with: Data(marker))
                longEntry.replaceSubrange(100..<108, with: octalField(0o644, length: 8))
                longEntry.replaceSubrange(108..<116, with: octalField(0, length: 8))
                longEntry.replaceSubrange(116..<124, with: octalField(0, length: 8))
                longEntry.replaceSubrange(124..<136, with: octalField(nameBytes.count + 1, length: 12))
                longEntry.replaceSubrange(136..<148, with: octalField(0, length: 12))
                longEntry[156] = UInt8(ascii: "L")
                for i in 148..<156 { longEntry[i] = UInt8(ascii: " ") }
                let lsum = longEntry.reduce(0) { $0 + Int($1) }
                let lchk = Array(String(format: "%06o", lsum).utf8) + [0, UInt8(ascii: " ")]
                longEntry.replaceSubrange(148..<156, with: Data(lchk))
                out.append(longEntry)
                var nameData = Data(nameBytes)
                nameData.append(0)
                let pad = (512 - nameData.count % 512) % 512
                out.append(nameData)
                if pad > 0 { out.append(Data(count: pad)) }
                h.replaceSubrange(0..<100, with: Data(nameBytes.prefix(100)))
            } else {
                h.replaceSubrange(0..<nameBytes.count, with: Data(nameBytes))
            }
            h.replaceSubrange(100..<108, with: octalField(mode, length: 8))
            h.replaceSubrange(108..<116, with: octalField(0, length: 8))
            h.replaceSubrange(116..<124, with: octalField(0, length: 8))
            h.replaceSubrange(124..<136, with: octalField(size, length: 12))
            h.replaceSubrange(136..<148, with: octalField(Int(Date().timeIntervalSince1970), length: 12))
            h[156] = typeflag
            let magic = Array("ustar".utf8) + [0, 0x30, 0x30] // "ustar\0" + "00"
            h.replaceSubrange(257..<265, with: Data(magic))
            for i in 148..<156 { h[i] = UInt8(ascii: " ") }
            let sum = h.reduce(0) { $0 + Int($1) }
            let chk = Array(String(format: "%06o", sum).utf8) + [0, UInt8(ascii: " ")]
            h.replaceSubrange(148..<156, with: Data(chk))
            out.append(h)
        }

        func add(_ url: URL, arcName: String) throws {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return }
            if isDir.boolValue {
                appendHeader(name: arcName + "/", size: 0, mode: 0o755, typeflag: UInt8(ascii: "5"))
                let children = (try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: [])) ?? []
                for c in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                    try add(c, arcName: arcName + "/" + c.lastPathComponent)
                }
            } else {
                var mode = 0o644
                if let attrs = try? fm.attributesOfItem(atPath: url.path),
                   let m = attrs[.posixPermissions] as? Int {
                    mode = m & 0o777
                }
                let fileData = try Data(contentsOf: url)
                appendHeader(name: arcName, size: fileData.count, mode: mode, typeflag: UInt8(ascii: "0"))
                out.append(fileData)
                let pad = (512 - fileData.count % 512) % 512
                if pad > 0 { out.append(Data(count: pad)) }
            }
        }

        for url in files {
            try add(url, arcName: url.lastPathComponent)
        }
        out.append(Data(count: 1024))
        return out
    }
}

// MARK: - 对外服务

enum ArchiveService {
    static let fm = FileManager.default

    // MARK: ZIP 包内直接浏览（不解压）

    struct ZipEntry: Identifiable, Hashable {
        let path: String
        let isDirectory: Bool
        let size: Int64
        var id: String { path }
        var name: String { path.components(separatedBy: "/").last ?? path }
    }

    /// 列出 zip 内全部条目
    static func zipEntries(_ url: URL) throws -> [ZipEntry] {
        let archive = try Archive(url: url, accessMode: .read)
        return archive.map { entry in
            let isDir = entry.type == .directory || entry.path.hasSuffix("/")
            return ZipEntry(path: entry.path, isDirectory: isDir, size: Int64(entry.uncompressedSize))
        }
    }

    /// 解压单个条目到目标目录，返回落盘文件
    static func extractEntry(_ url: URL, entryPath: String, into dir: URL) throws -> URL {
        let archive = try Archive(url: url, accessMode: .read)
        guard let entry = archive.first(where: { $0.path == entryPath }) else {
            throw FileOpError.sourceNotFound(entryPath)
        }
        let dest = dir.appendingPathComponent((entryPath as NSString).lastPathComponent)
        _ = try archive.extract(entry, to: dest)
        return dest
    }

    /// 把修改后的文件写回 zip（删除旧条目 + 追加）
    static func updateEntry(_ url: URL, entryPath: String, from local: URL) throws {
        let archive = try Archive(url: url, accessMode: .update)
        if let old = archive.first(where: { $0.path == entryPath }) {
            try archive.remove(old)
        }
        let base = local.deletingLastPathComponent()
        try archive.addEntry(with: entryPath, relativeTo: base)
    }

    static func isArchive(_ item: FileItem) -> Bool {
        archiveKind(of: item.url) != nil || NativeArchiveService.canHandle(item)
    }

    enum ArchiveKind {
        case zip, tar, tarGz
    }

    static func archiveKind(of url: URL) -> ArchiveKind? {
        let lower = url.lastPathComponent.lowercased()
        if lower.hasSuffix(".tar.gz") { return .tarGz }
        if lower.hasSuffix(".tgz") { return .tarGz }
        if lower.hasSuffix(".tar") { return .tar }
        if lower.hasSuffix(".zip") { return .zip }
        return nil
    }

    /// 解压到 dir 下的「归档名/」子目录，返回实际目标
    static func extract(_ url: URL, into dir: URL) throws -> URL {
        // 7z / RAR 走 p7zip C++ 桥接
        let item = FileItem(url: url, isDirectory: false, size: 0,
                            modificationDate: nil, permissions: 0, owner: "", group: "")
        if NativeArchiveService.canHandle(item) {
            return try NativeArchiveService.extract(item, into: dir)
        }
        guard let kind = archiveKind(of: url) else {
            throw FileOpError.invalidName("不支持的归档格式")
        }
        let lower = url.lastPathComponent.lowercased()
        var base: String
        if lower.hasSuffix(".tar.gz") {
            base = String(url.lastPathComponent.dropLast(7))
        } else if lower.hasSuffix(".tgz") {
            base = String(url.lastPathComponent.dropLast(4))
        } else {
            base = url.deletingPathExtension().lastPathComponent
        }
        if base.isEmpty { base = "extracted" }
        let dest = FileOperations.uniqueDestination(
            for: URL(fileURLWithPath: base), in: dir)
        try fm.createDirectory(at: dest, withIntermediateDirectories: false)

        switch kind {
        case .zip:
            try fm.unzipItem(at: url, to: dest)
        case .tar:
            let raw = try Data(contentsOf: url)
            _ = try Tar.unpack(data: raw, to: dest)
        case .tarGz:
            let raw = try Data(contentsOf: url)
            let tarData = try Gzip.gunzip(raw)
            _ = try Tar.unpack(data: tarData, to: dest)
        }
        return dest
    }

    static func createZip(files: [URL], into dir: URL) throws -> URL {
        let dest = dir.appendingPathComponent(archiveName(for: files, ext: "zip"))
        if fm.fileExists(atPath: dest.path) { throw FileOpError.destinationExists(dest.path) }
        let archive = try Archive(url: dest, accessMode: .create)
        for url in files {
            var isDir: ObjCBool = false
            _ = fm.fileExists(atPath: url.path, isDirectory: &isDir)
            if isDir.boolValue {
                let prefix = url.path + "/"
                let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: nil)
                while let child = enumerator?.nextObject() as? URL {
                    let rel = child.path.hasPrefix(prefix)
                        ? String(child.path.dropFirst(prefix.count))
                        : child.lastPathComponent
                    try archive.addEntry(with: rel, relativeTo: url.deletingLastPathComponent())
                }
            } else {
                try archive.addEntry(with: url.lastPathComponent,
                                     relativeTo: url.deletingLastPathComponent())
            }
        }
        return dest
    }

    static func createTarGz(files: [URL], into dir: URL) throws -> URL {
        let dest = dir.appendingPathComponent(archiveName(for: files, ext: "tar.gz"))
        if fm.fileExists(atPath: dest.path) { throw FileOpError.destinationExists(dest.path) }
        let tar = try Tar.pack(files: files)
        let gz = try Gzip.gzipCompress(tar)
        try gz.write(to: dest, options: .atomic)
        return dest
    }

    private static func archiveName(for files: [URL], ext: String) -> String {
        let base = files.count == 1
            ? files[0].lastPathComponent
            : "Archive-\(Int(Date().timeIntervalSince1970))"
        return base + "." + ext
    }
}
