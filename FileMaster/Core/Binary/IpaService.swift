import Foundation

// MARK: - IPA 工具箱服务（对应 MT 的 APK 编辑）

struct AppSummary {
    let bundleID: String
    let displayName: String
    let version: String
    let build: String
    let executableName: String
    let minOS: String
    let iconCandidates: [String]
}

enum IpaService {
    static let fm = FileManager.default

    /// 解包 ipa 到 dir 下，返回 .app 目录
    static func unpack(_ ipa: URL, into dir: URL) throws -> URL {
        let dest = try ArchiveService.extract(ipa, into: dir)
        let contents = (try? fm.contentsOfDirectory(at: dest, includingPropertiesForKeys: nil)) ?? []
        if let app = contents.first(where: { $0.pathExtension == "app" }) {
            return app
        }
        if let payload = contents.first(where: { $0.lastPathComponent.caseInsensitiveCompare("Payload") == .orderedSame }) {
            let apps = (try? fm.contentsOfDirectory(at: payload, includingPropertiesForKeys: nil)) ?? []
            if let app = apps.first(where: { $0.pathExtension == "app" }) {
                return app
            }
        }
        return dest
    }

    static func summary(appDir: URL) -> AppSummary? {
        let plistURL = appDir.appendingPathComponent("Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let p = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            return nil
        }
        var icons: [String] = []
        if let arr = p["CFBundleIconFiles"] as? [String] { icons += arr }
        if let s = p["CFBundleIconName"] as? String { icons.append(s) }
        if let dict = p["CFBundleIcons"] as? [String: Any],
           let primary = dict["CFBundlePrimaryIcon"] as? [String: Any],
           let arr = primary["CFBundleIconFiles"] as? [String] {
            icons += arr
        }
        let exe = (p["CFBundleExecutable"] as? String)
            ?? appDir.lastPathComponent.replacingOccurrences(of: ".app", with: "")
        return AppSummary(
            bundleID: (p["CFBundleIdentifier"] as? String) ?? "",
            displayName: (p["CFBundleDisplayName"] as? String) ?? (p["CFBundleName"] as? String) ?? appDir.lastPathComponent,
            version: (p["CFBundleShortVersionString"] as? String) ?? "",
            build: (p["CFBundleVersion"] as? String) ?? "",
            executableName: exe,
            minOS: (p["MinimumOSVersion"] as? String) ?? "",
            iconCandidates: icons)
    }

    static func executableURL(appDir: URL, summary: AppSummary?) -> URL {
        let name = summary?.executableName
            ?? appDir.lastPathComponent.replacingOccurrences(of: ".app", with: "")
        return appDir.appendingPathComponent(name)
    }

    static func iconURL(appDir: URL, summary: AppSummary?) -> URL? {
        guard let summary else { return nil }
        // 优先带 @2x/@3x 的高清变体
        for cand in summary.iconCandidates {
            for scale in ["@3x", "@2x", ""] {
                let url = appDir.appendingPathComponent(cand + scale + ".png")
                if fm.fileExists(atPath: url.path) { return url }
            }
        }
        return nil
    }

    /// 把修改后的 .app 目录重新打包为 ipa（Payload/<name>.app 结构）
    /// 用硬链接构建临时 Payload 布局，零拷贝
    static func repack(appDir: URL, into dir: URL, executableOverride: URL? = nil) throws -> URL {
        let stamp = Int(Date().timeIntervalSince1970)
        let work = dir.appendingPathComponent(".fm_ipa_work_\(stamp)")
        let payloadApp = work.appendingPathComponent("Payload").appendingPathComponent(appDir.lastPathComponent)
        try fm.createDirectory(at: payloadApp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        var stack = [appDir]
        while let d = stack.popLast() {
            let rel = d.path.hasPrefix(appDir.path)
                ? String(d.path.dropFirst(appDir.path.count))
                : ""
            let targetDir = payloadApp.appendingPathComponent(rel)
            try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
            let children = (try? fm.contentsOfDirectory(at: d, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
            for c in children {
                let isDir = (try? c.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                if isDir {
                    stack.append(c)
                } else {
                    let t = targetDir.appendingPathComponent(c.lastPathComponent)
                    if Darwin.link(c.path, t.path) != 0 {
                        try fm.copyItem(at: c, to: t)
                    }
                }
            }
        }
        // 砸壳场景：用解密后的可执行文件替换 Payload 里的原件。
        // 注意 Payload 里是原文件的硬链接，必须先 unlink 再写入，避免改到原始 App。
        if let override = executableOverride {
            let execTarget = payloadApp.appendingPathComponent(
                IpaService.summary(appDir: appDir)?.executableName ?? appDir.lastPathComponent
            )
            if fm.fileExists(atPath: execTarget.path) {
                try fm.removeItem(at: execTarget)
            }
            try fm.copyItem(at: override, to: execTarget)
            if let ldid = findLdid() {
                _ = ProcessRunner.run("\(ldid.path) -S \(execTarget.path)")
            }
        }
        return try ArchiveService.createZip(files: [work.appendingPathComponent("Payload")], into: dir)
    }

    /// 越狱/TrollStore 环境下可能存在 ldid，用于重签
    static func findLdid() -> URL? {
        let candidates = [
            "/usr/bin/ldid",
            "/usr/local/bin/ldid",
            "/var/jb/usr/bin/ldid",
            "/var/LIB/usr/bin/ldid",
            "/opt/procursus/usr/bin/ldid",
        ]
        for c in candidates where fm.isExecutableFile(atPath: c) {
            return URL(fileURLWithPath: c)
        }
        return nil
    }
}
