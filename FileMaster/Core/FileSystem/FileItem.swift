import Foundation

/// 文件系统条目的只读快照。
struct FileItem: Identifiable, Hashable {
    let url: URL
    let isDirectory: Bool
    let size: Int64
    let modificationDate: Date?
    /// POSIX mode（如 0o755），加载失败为 0
    let permissions: UInt16
    let owner: String
    let group: String

    var id: URL { url }
    var name: String { url.lastPathComponent }
    var isHidden: Bool { name.hasPrefix(".") }

    var path: String { url.path }

    /// rwxr-xr-x 形式
    var permissionsText: String {
        var s = ""
        let m = permissions
        for shift in [6, 3, 0] {
            let triad = (m >> shift) & 0o7
            s += (triad & 4 != 0 ? "r" : "-")
            s += (triad & 2 != 0 ? "w" : "-")
            s += (triad & 1 != 0 ? "x" : "-")
        }
        return s
    }

    var octalText: String {
        String(permissions, radix: 8)
    }

    var sizeText: String {
        if isDirectory { return "—" }
        return ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }

    var dateText: String {
        guard let date = modificationDate else { return "" }
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.string(from: date)
    }

    /// 目录显示其直接子项数（不递归），列表用
    var directoryHint: String? {
        isDirectory ? nil : nil
    }
}
