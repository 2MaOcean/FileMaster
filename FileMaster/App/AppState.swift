import SwiftUI

extension Notification.Name {
    /// 权限环境变化（Darksword 提权成功后发出），浏览器据此切换到全盘模式。
    static let fmPrivilegeDidChange = Notification.Name("fm.privilegeDidChange")
}

/// Darksword 提权流程状态。hybrid = 无沙盒混合模式（用户域读写），succeeded = root。
enum DarkswordPhase: String {
    case idle, running, hybrid, succeeded, partial, failed
}

/// 全局应用状态：权限环境、设置项、书签与最近打开。
final class AppState: ObservableObject {
    /// 运行环境权限级别，启动时检测一次。
    @Published var privilege: PrivilegeLevel = .detect()

    // MARK: - Darksword 提权

    @Published var darkswordPhase: DarkswordPhase = .idle
    @Published var darkswordLog: String = ""
    @Published var darkswordProgress: Double = 0
    @Published var showDarkswordConfirm = false

    /// 重新检测权限环境；脱离沙盒时广播，让浏览器切换全盘模式。
    func redetectPrivilege() {
        let old = privilege
        privilege = .detect()
        if old != privilege {
            objectWillChange.send()
            NotificationCenter.default.post(name: .fmPrivilegeDidChange, object: nil)
        }
    }

    /// 第一段：exploit + 越沙盒 → 混合模式（用户域全盘读写）。
    func runDarksword() {
        guard privilege == .sandbox, darkswordPhase != .running else { return }
        darkswordPhase = .running
        darkswordLog = ""
        darkswordProgress = 0

        DarkswordService.attemptHybrid(
            onLog: { [weak self] msg in
                DispatchQueue.main.async {
                    self?.darkswordLog += msg + "\n"
                    // 日志无限增长保护
                    if self?.darkswordLog.count ?? 0 > 200_000 {
                        self?.darkswordLog = String((self?.darkswordLog ?? "").suffix(100_000))
                    }
                }
            },
            onProgress: { [weak self] p in
                DispatchQueue.main.async { self?.darkswordProgress = p }
            }
        ) { [weak self] outcome in
            guard let self else { return }
            switch outcome {
            case .alreadyRoot:
                self.darkswordPhase = .succeeded
                self.redetectPrivilege()
            case .hybrid:
                self.darkswordPhase = .hybrid
                self.redetectPrivilege()
            case .partial:
                self.darkswordPhase = .partial
            case .root:
                self.darkswordPhase = .succeeded
                self.redetectPrivilege()
            case .failed(let reason):
                self.darkswordPhase = .failed
                self.darkswordLog += "\n[结果] \(reason)\n"
            }
        }
    }

    /// 第二段（可选）：混合模式升级为 root（换 launchd ucred）。
    func elevateToRoot() {
        guard privilege != .sandbox, darkswordPhase != .running else { return }
        darkswordPhase = .running
        DarkswordService.elevateToRoot(
            onLog: { [weak self] msg in
                DispatchQueue.main.async {
                    self?.darkswordLog += msg + "\n"
                }
            }
        ) { [weak self] outcome in
            guard let self else { return }
            switch outcome {
            case .root:
                self.darkswordPhase = .succeeded
                self.redetectPrivilege()
            case .failed(let reason):
                self.darkswordPhase = .hybrid // 回到混合模式状态
                self.darkswordLog += "\n[结果] \(reason)\n"
            default:
                self.darkswordPhase = .hybrid
            }
        }
    }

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
