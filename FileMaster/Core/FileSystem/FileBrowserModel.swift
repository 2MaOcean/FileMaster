import Foundation
import Darwin
import Combine

enum SortField: String, CaseIterable, Identifiable {
    case name, size, date
    var id: String { rawValue }
    var label: String {
        switch self {
        case .name: return "名称"
        case .size: return "大小"
        case .date: return "修改时间"
        }
    }
}

/// 单个浏览器页面的模型：目录加载、排序、多选、搜索。
@MainActor
final class FileBrowserModel: ObservableObject {
    @Published private(set) var path: URL
    @Published private(set) var items: [FileItem] = []
    @Published private(set) var isLoading = false

    @Published var showHidden: Bool {
        didSet {
            UserDefaults.standard.set(showHidden, forKey: "fm.showHidden")
            if oldValue != showHidden { reload() }
        }
    }
    @Published var sortField: SortField {
        didSet { UserDefaults.standard.set(sortField.rawValue, forKey: "fm.sortField") }
    }
    @Published var sortAscending: Bool {
        didSet { UserDefaults.standard.set(sortAscending, forKey: "fm.sortAscending") }
    }

    @Published var isMultiSelect = false
    @Published var selection: Set<URL> = []
    @Published var isSearching = false

    private var loadGeneration = 0
    private var privilegeObserver: NSObjectProtocol?

    init(startAt: URL? = nil) {
        let start = startAt
            ?? PrivilegeLevel.detect().homeDirectories.first
            ?? URL(fileURLWithPath: "/")
        path = start
        showHidden = UserDefaults.standard.bool(forKey: "fm.showHidden")
        sortField = (UserDefaults.standard.string(forKey: "fm.sortField"))
            .flatMap(SortField.init) ?? .name
        sortAscending = UserDefaults.standard.object(forKey: "fm.sortAscending") as? Bool ?? true
        reload()

        // Darksword 提权成功后：若停在沙盒目录，自动切到根目录全盘浏览。
        privilegeObserver = NotificationCenter.default.addObserver(
            forName: .fmPrivilegeDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.handlePrivilegeChange() }
        }
    }

    deinit {
        if let token = privilegeObserver {
            NotificationCenter.default.removeObserver(token)
        }
    }

    private func handlePrivilegeChange() {
        guard PrivilegeLevel.detect() != .sandbox else { return }
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        if let docs, path.path.hasPrefix(docs.path) {
            path = URL(fileURLWithPath: "/")
            reload()
        }
    }

    // MARK: - 导航

    var canGoUp: Bool { path.pathComponents.count > 1 }

    var breadcrumb: [(name: String, url: URL)] {
        var comps = path.pathComponents
        var result: [(String, URL)] = []
        if comps.first == "/" {
            result.append(("/", URL(fileURLWithPath: "/")))
            comps.removeFirst()
        }
        var current = "/"
        for c in comps where c != "/" {
            current = (current as NSString).appendingPathComponent(c)
            result.append((c, URL(fileURLWithPath: current)))
        }
        return result
    }

    func navigate(to url: URL) {
        path = url
        selection = []
        isMultiSelect = false
        reload()
    }

    func goUp() {
        guard canGoUp else { return }
        navigate(to: path.deletingLastPathComponent())
    }

    func reload() {
        loadGeneration += 1
        let gen = loadGeneration
        let url = path
        let hidden = showHidden
        isLoading = true
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                FileBrowserModel.readDirectory(url, showHidden: hidden)
            }.value
            guard gen == loadGeneration, url == path else { return }
            items = result
            isLoading = false
        }
    }

    // MARK: - 排序

    var displayedItems: [FileItem] { sorted(items) }

    func sorted(_ list: [FileItem]) -> [FileItem] {
        list.sorted { a, b in
            if a.isDirectory != b.isDirectory { return a.isDirectory }
            let cmp: ComparisonResult
            switch sortField {
            case .name:
                cmp = a.name.localizedStandardCompare(b.name)
            case .size:
                cmp = a.size == b.size ? .orderedSame
                    : (a.size < b.size ? .orderedAscending : .orderedDescending)
            case .date:
                let da = a.modificationDate ?? .distantPast
                let db = b.modificationDate ?? .distantPast
                cmp = da == db ? .orderedSame : (da < db ? .orderedAscending : .orderedDescending)
            }
            return sortAscending ? cmp == .orderedAscending : cmp == .orderedDescending
        }
    }

    // MARK: - 多选

    func toggleSelection(_ item: FileItem) {
        if selection.contains(item.url) {
            selection.remove(item.url)
        } else {
            selection.insert(item.url)
        }
        if selection.isEmpty { isMultiSelect = false }
    }

    func selectAll() {
        selection = Set(items.map(\.url))
    }

    func clearSelection() {
        selection = []
        isMultiSelect = false
    }

    // MARK: - 搜索

    func search(_ query: String) async -> [FileItem] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        isSearching = true
        let root = path
        let results = await Task.detached(priority: .userInitiated) {
            FileBrowserModel.searchFiles(root: root, query: q, maxDepth: 6, maxResults: 500)
        }.value
        isSearching = false
        return sorted(results)
    }

    // MARK: - 后台读取

    nonisolated static func readDirectory(_ url: URL, showHidden: Bool) -> [FileItem] {
        let fm = FileManager.default
        let options: FileManager.DirectoryEnumerationOptions = showHidden ? [] : [.skipsHiddenFiles]
        guard let list = try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: options) else {
            return []
        }
        return list.map { makeItem(url: $0, isDirectoryHint: nil) }
    }

    nonisolated private static func userName(_ uid: Int) -> String? {
        guard let pw = getpwuid(uid_t(uid)) else { return nil }
        return String(cString: pw.pointee.pw_name)
    }

    nonisolated private static func groupName(_ gid: Int) -> String? {
        guard let gr = getgrgid(gid_t(gid)) else { return nil }
        return String(cString: gr.pointee.gr_name)
    }

    nonisolated static func makeItem(url: URL, isDirectoryHint: Bool?) -> FileItem {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        let exists = fm.fileExists(atPath: url.path, isDirectory: &isDir)
        let isDirectory = isDirectoryHint ?? (exists && isDir.boolValue)
        var size: Int64 = 0
        var date: Date?
        var mode: UInt16 = 0
        var owner = ""
        var group = ""
        if let attrs = try? fm.attributesOfItem(atPath: url.path) {
            size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            date = attrs[.modificationDate] as? Date
            mode = (attrs[.posixPermissions] as? NSNumber)?.uint16Value ?? 0
            let uid = (attrs[.ownerAccountID] as? NSNumber)?.intValue ?? -1
            let gid = (attrs[.groupOwnerAccountID] as? NSNumber)?.intValue ?? -1
            owner = uid >= 0 ? (userName(uid) ?? String(uid)) : ""
            group = gid >= 0 ? (groupName(gid) ?? String(gid)) : ""
        }
        return FileItem(url: url, isDirectory: isDirectory, size: size,
                        modificationDate: date, permissions: mode,
                        owner: owner, group: group)
    }

    nonisolated private static func searchFiles(root: URL, query: String, maxDepth: Int, maxResults: Int) -> [FileItem] {
        var results: [FileItem] = []
        let fm = FileManager.default
        let q = query.lowercased()
        func walk(_ dir: URL, depth: Int) {
            guard depth <= maxDepth, results.count < maxResults else { return }
            let children = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [])) ?? []
            for child in children {
                if results.count >= maxResults { return }
                if child.lastPathComponent.lowercased().contains(q) {
                    results.append(makeItem(url: child, isDirectoryHint: nil))
                }
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: child.path, isDirectory: &isDir), isDir.boolValue {
                    walk(child, depth: depth + 1)
                }
            }
        }
        walk(root, depth: 0)
        return results
    }
}
