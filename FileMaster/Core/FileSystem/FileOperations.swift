import Foundation
import Darwin

enum FileOpError: LocalizedError {
    case destinationExists(String)
    case sourceNotFound(String)
    case permissionDenied(String)
    case invalidName(String)

    var errorDescription: String? {
        switch self {
        case .destinationExists(let p): return "目标已存在：\(p)"
        case .sourceNotFound(let p): return "源不存在：\(p)"
        case .permissionDenied(let p): return "权限不足：\(p)"
        case .invalidName(let n): return "无效名称：\(n)"
        }
    }
}

/// 剪贴板内容（复制/剪切待粘贴的条目）
struct ClipboardContent: Identifiable {
    enum Mode { case copy, cut }
    let id = UUID()
    let mode: Mode
    let urls: [URL]
}

enum FileOperations {
    static let fm = FileManager.default

    // MARK: - 新建

    static func createFolder(at url: URL) throws {
        try fm.createDirectory(at: url, withIntermediateDirectories: false)
    }

    static func createFile(at url: URL, data: Data = Data()) throws {
        guard !url.lastPathComponent.contains("/") else { throw FileOpError.invalidName(url.lastPathComponent) }
        if !fm.createFile(atPath: url.path, contents: data, attributes: [.posixPermissions: 0o644]) {
            throw FileOpError.permissionDenied(url.path)
        }
    }

    // MARK: - 重命名

    static func rename(_ url: URL, to newName: String) throws {
        let trimmed = newName.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !trimmed.contains("/") else { throw FileOpError.invalidName(newName) }
        guard trimmed != url.lastPathComponent else { return }
        let dest = url.deletingLastPathComponent().appendingPathComponent(trimmed)
        if fm.fileExists(atPath: dest.path) { throw FileOpError.destinationExists(dest.path) }
        try fm.moveItem(at: url, to: dest)
    }

    // MARK: - 删除 / 回收站

    static func delete(_ urls: [URL]) throws {
        for url in urls {
            try fm.removeItem(at: url)
        }
    }

    /// 移入回收站（同卷 rename 极快；跨卷回退复制+删除；再失败直接删）
    static func moveToTrash(_ urls: [URL], trashRoot: URL) throws {
        try fm.createDirectory(at: trashRoot, withIntermediateDirectories: true)
        let stamp = Int(Date().timeIntervalSince1970 * 1000)
        for (i, url) in urls.enumerated() {
            let dest = trashRoot.appendingPathComponent("\(stamp)_\(i)_\(url.lastPathComponent)")
            if Darwin.rename(url.path, dest.path) == 0 { continue }
            if errno == EXDEV {
                do {
                    try fm.copyItem(at: url, to: dest)
                    try fm.removeItem(at: url)
                } catch {
                    try fm.removeItem(at: url)
                }
            } else {
                try fm.removeItem(at: url)
            }
        }
    }

    // MARK: - 复制 / 粘贴 / 移动

    static func copy(_ urls: [URL], to dir: URL) throws {
        for src in urls {
            let dest = uniqueDestination(for: src, in: dir)
            try fm.copyItem(at: src, to: dest)
        }
    }

    static func move(_ urls: [URL], to dir: URL) throws {
        for src in urls {
            let dest = dir.appendingPathComponent(src.lastPathComponent)
            if fm.fileExists(atPath: dest.path) {
                throw FileOpError.destinationExists(dest.path)
            }
            // 同卷用 rename(2)；跨卷（errno == EXDEV）回退 copy + delete
            if Darwin.rename(src.path, dest.path) == 0 { continue }
            if errno == EXDEV {
                try fm.copyItem(at: src, to: dest)
                try fm.removeItem(at: src)
            } else {
                throw FileOpError.permissionDenied(src.path)
            }
        }
    }

    /// 目标已存在时生成「xxx (2)」式唯一名
    static func uniqueDestination(for src: URL, in dir: URL) -> URL {
        var dest = dir.appendingPathComponent(src.lastPathComponent)
        if !fm.fileExists(atPath: dest.path) { return dest }
        let base = src.deletingPathExtension().lastPathComponent
        let ext = src.pathExtension
        for i in 2...4096 {
            let name = ext.isEmpty ? "\(base) (\(i))" : "\(base) (\(i)).\(ext)"
            let candidate = dir.appendingPathComponent(name)
            if !fm.fileExists(atPath: candidate.path) {
                dest = candidate
                break
            }
        }
        return dest
    }

    // MARK: - 时间

    static func setModDate(_ url: URL, date: Date) throws {
        try fm.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    }

    // MARK: - 权限 / 所有者

    /// modeOctal 形如 "755"
    static func setPermissions(_ url: URL, modeOctal: String) throws {
        guard let mode = UInt32(modeOctal, radix: 8), mode <= 0o7777 else {
            throw FileOpError.invalidName("权限八进制 \(modeOctal)")
        }
        if chmod(url.path, mode_t(mode)) != 0 {
            throw FileOpError.permissionDenied(url.path)
        }
    }

    static func setOwner(_ url: URL, uid: Int, gid: Int) throws {
        if chown(url.path, uid_t(uid), gid_t(gid)) != 0 {
            throw FileOpError.permissionDenied("chown（通常需要 root）")
        }
    }

    // MARK: - 统计

    /// 递归目录大小（后台调用）
    static func directorySize(_ url: URL, maxEntries: Int = 200_000) -> Int64 {
        var total: Int64 = 0
        var count = 0
        var stack = [url]
        while let dir = stack.popLast() {
            guard count < maxEntries else { break }
            let children = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey], options: [])) ?? []
            for child in children {
                count += 1
                let vals = try? child.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
                if vals?.isDirectory == true {
                    stack.append(child)
                } else {
                    total += Int64(vals?.fileSize ?? 0)
                }
            }
        }
        return total
    }
}
