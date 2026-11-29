import Foundation

// MARK: - 应用管理（对应 MT 的应用管理，iOS 化）

struct InstalledApp: Identifiable {
    let bundleURL: URL
    let displayName: String
    let bundleID: String
    let version: String
    let isSystem: Bool

    var id: URL { bundleURL }
    var name: String { bundleURL.lastPathComponent }
}

enum AppManager {
    static let fm = FileManager.default

    static func isAvailable() -> Bool {
        userAppsRoot() != nil || systemAppsReadable()
    }

    /// 用户 App 容器根（越狱 / TrollStore 下可读）
    static func userAppsRoot() -> URL? {
        let candidates = [
            "/var/containers/Bundle/Application",
            "/private/var/containers/Bundle/Application",
            "/var/containers/Bundle/Application/.staged",
        ]
        for c in candidates where fm.isReadableFile(atPath: c) {
            return URL(fileURLWithPath: c)
        }
        return nil
    }

    static func systemAppsReadable() -> Bool {
        fm.isReadableFile(atPath: "/Applications")
    }

    static func scan() -> [InstalledApp] {
        var result: [InstalledApp] = []
        if let root = userAppsRoot() {
            let groups = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [])) ?? []
            for g in groups {
                let apps = (try? fm.contentsOfDirectory(at: g, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
                for app in apps where app.pathExtension == "app" {
                    if let a = make(app: app, isSystem: false) {
                        result.append(a)
                    }
                }
            }
        }
        if systemAppsReadable() {
            let apps = (try? fm.contentsOfDirectory(at: URL(fileURLWithPath: "/Applications"), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
            for app in apps where app.pathExtension == "app" {
                if let a = make(app: app, isSystem: true) {
                    result.append(a)
                }
            }
        }
        return result.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    }

    private static func make(app: URL, isSystem: Bool) -> InstalledApp? {
        guard let data = try? Data(contentsOf: app.appendingPathComponent("Info.plist")),
              let p = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            return nil
        }
        let name = (p["CFBundleDisplayName"] as? String) ?? (p["CFBundleName"] as? String) ?? app.lastPathComponent
        return InstalledApp(
            bundleURL: app,
            displayName: name,
            bundleID: (p["CFBundleIdentifier"] as? String) ?? "",
            version: (p["CFBundleShortVersionString"] as? String) ?? "",
            isSystem: isSystem)
    }

    /// 提取为 ipa（输出到目标目录）
    static func extractIPA(_ app: InstalledApp, into dir: URL) throws -> URL {
        try IpaService.repack(appDir: app.bundleURL, into: dir)
    }

    /// root 下按 bundleID 查找数据容器（供「打开沙盒数据」）
    static func dataContainer(for bundleID: String) -> URL? {
        guard bundleID != "" else { return nil }
        let roots = ["/var/mobile/Containers/Data/Application", "/private/var/mobile/Containers/Data/Application"]
        for r in roots {
            let base = URL(fileURLWithPath: r)
            let dirs = (try? fm.contentsOfDirectory(at: base, includingPropertiesForKeys: nil, options: [])) ?? []
            for d in dirs {
                let metas = (try? fm.contentsOfDirectory(at: d, includingPropertiesForKeys: nil, options: [])) ?? []
                for m in metas where m.lastPathComponent.hasSuffix(".com.apple.mobile_container_manager.metadata.plist") {
                    guard let data = try? Data(contentsOf: m),
                          let p = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
                          (p["MCMMetadataIdentifier"] as? String) == bundleID else { continue }
                    return d
                }
            }
        }
        return nil
    }
}
