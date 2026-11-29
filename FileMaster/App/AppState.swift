import SwiftUI

/// 全局应用状态：权限环境、设置项、书签与最近打开。
final class AppState: ObservableObject {
    /// 运行环境权限级别，启动时检测一次。
    @Published var privilege: PrivilegeLevel = .detect()

    // 排序/隐藏文件等浏览设置由 FileBrowserModel 持有并持久化。

    // MARK: - 书签 / 最近

    @AppStorage("bookmarks") private var bookmarksRaw = ""
    @AppStorage("recentFiles") private var recentRaw = ""

    var bookmarks: [URL] {
        bookmarksRaw.split(separator: "\n").compactMap { URL(string: String($0)) }
    }

    func toggleBookmark(_ url: URL) {
        var list = bookmarks
        if let idx = list.firstIndex(of: url) {
            list.remove(at: idx)
        } else {
            list.insert(url, at: 0)
        }
        bookmarksRaw = list.prefix(50).map(\.absoluteString).joined(separator: "\n")
        objectWillChange.send()
    }

    func isBookmarked(_ url: URL) -> Bool {
        bookmarks.contains(url)
    }

    var recentFiles: [URL] {
        recentRaw.split(separator: "\n").compactMap { URL(string: String($0)) }
    }

    func noteRecent(_ url: URL) {
        var list = recentFiles.filter { $0 != url }
        list.insert(url, at: 0)
        recentRaw = list.prefix(20).map(\.absoluteString).joined(separator: "\n")
    }

    func clearRecent() {
        recentRaw = ""
    }
}
