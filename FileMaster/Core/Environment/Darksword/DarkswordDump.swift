import Foundation
import Darwin

// MARK: - App 砸壳提取（FairPlay 解密，基于 lara decrypt.m）

/// 依赖本次会话已完成的 DarkSword 提权（内核原语存活 + uid 0）。
enum DarkswordDump {
    /// 内核原语是否可用（用于 UI 判断走解密提取还是普通提取）
    static var isReady: Bool {
        DarkswordBridge.isDumpReady()
    }

    /// 二进制是否 FairPlay 加密；读取失败返回 nil
    static func encryptedStatus(app: InstalledApp) -> Bool? {
        guard let exec = executableName(app: app) else { return nil }
        let path = app.bundleURL.appendingPathComponent(exec).path
        guard FileManager.default.isReadableFile(atPath: path) else { return nil }
        return DarkswordBridge.isEncryptedBinary(path)
    }

    private static func executableName(app: InstalledApp) -> String? {
        let plist = app.bundleURL.appendingPathComponent("Info.plist")
        guard let data = try? Data(contentsOf: plist),
              let p = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            return nil
        }
        return (p["CFBundleExecutable"] as? String) ?? app.bundleID
    }

    /// 砸壳并打包 IPA。目标 App 未运行时会自动拉起再等进程出现。
    /// - Returns: 生成的 ipa URL
    static func extractDecryptedIPA(
        app: InstalledApp,
        into dir: URL,
        onLog: @escaping (String) -> Void,
        onProgress: @escaping (Double) -> Void
    ) throws -> URL {
        guard let execName = executableName(app: app) else {
            throw CocoaError(.fileReadUnknown, userInfo: [NSLocalizedDescriptionKey: "无法读取 CFBundleExecutable"])
        }
        let execPath = app.bundleURL.appendingPathComponent(execName).path

        DarkswordBridge.setDumpLogBlock { msg in onLog(msg) }
        DarkswordBridge.setDumpProgressBlock { p in onProgress(p) }
        defer {
            DarkswordBridge.setDumpLogBlock(nil)
            DarkswordBridge.setDumpProgressBlock(nil)
        }

        // 1) 找目标进程；没有就拉起并等待
        var pid = DarkswordBridge.pid(ofProcess: execName)
        if pid <= 0 {
            onLog("[dump] 目标未运行，正在拉起 \(app.bundleID) …")
            _ = DarkswordBridge.launchApp(app.bundleID)
            for _ in 0..<16 {
                usleep(600_000)
                pid = DarkswordBridge.pid(ofProcess: execName)
                if pid > 0 { break }
            }
        }
        guard pid > 0 else {
            throw CocoaError(.fileReadUnknown, userInfo: [NSLocalizedDescriptionKey: "目标进程未找到，请手动打开该 App 后重试"])
        }

        // 2) 内核转储解密二进制
        let dumpURL = dir.appendingPathComponent(".fm_dump_\(Int(Date().timeIntervalSince1970))")
        defer { try? FileManager.default.removeItem(at: dumpURL) }
        onLog("[dump] pid=\(pid)，开始转储解密…")
        let rc = DarkswordBridge.dumpBinary(execPath, processName: execName, outputPath: dumpURL.path)
        guard rc == 0, FileManager.default.fileExists(atPath: dumpURL.path) else {
            throw CocoaError(.fileReadUnknown, userInfo: [NSLocalizedDescriptionKey: "解密失败（code=\(rc)），详见日志"])
        }
        onLog("[dump] 解密完成，重打包…")

        // 3) 用解密后的可执行文件重打包（有 ldid 就顺手 -S）
        let ipa = try IpaService.repack(appDir: app.bundleURL, into: dir, executableOverride: dumpURL)
        return ipa
    }
}
