import Foundation
import Darwin

// MARK: - App 砸壳提取（FairPlay 解密，基于 lara decrypt.m）

/// 依赖本次会话已完成的 DarkSword 提权（内核原语存活；混合模式或 root 均可）。
/// 两个入口：
///   - extractDecryptedIPA：应用管理里对已安装 App 砸壳提取
///   - dumpIPADownload：IPA 工具箱里对任意 .ipa 文件砸壳重打包（需设备已装同 bundleID 应用）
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

    /// 入口一：对已安装 App 砸壳并打包 IPA。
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
        let dumpURL = try dumpCore(installed: app, execName: execName, workDir: dir, onLog: onLog, onProgress: onProgress)
        defer { try? FileManager.default.removeItem(at: dumpURL) }
        onLog("[dump] 解密完成，重打包…")
        return try IpaService.repack(appDir: app.bundleURL, into: dir, executableOverride: dumpURL)
    }

    /// 入口二：对任意 .ipa 文件砸壳重打包（不覆盖原文件，输出 <原名>_decrypted.ipa）。
    /// 目标应用必须已安装并在可拉起状态（砸壳需要运行中的进程）。
    static func dumpIPADownload(
        ipaURL: URL,
        into dir: URL,
        onLog: @escaping (String) -> Void,
        onProgress: @escaping (Double) -> Void
    ) throws -> URL {
        let stamp = Int(Date().timeIntervalSince1970 * 1000)
        let work = FileManager.default.temporaryDirectory
            .appendingPathComponent("fm_dumpipa_\(stamp)")
        try? FileManager.default.removeItem(at: work)
        defer { try? FileManager.default.removeItem(at: work) }
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)

        // 1) 解包并读元数据
        onLog("[dump] 解包 \(ipaURL.lastPathComponent) …")
        let appDir = try IpaService.unpack(ipaURL, into: work)
        guard let summary = IpaService.summary(appDir: appDir) else {
            throw CocoaError(.fileReadUnknown, userInfo: [NSLocalizedDescriptionKey: "无法读取包内 Info.plist"])
        }
        let exe = IpaService.executableURL(appDir: appDir, summary: summary)
        if MachOParser.looksLikeMachO(exe), let mi = try? MachOParser.parse(exe), mi.cryptid == 0 {
            throw CocoaError(.fileReadUnknown, userInfo: [NSLocalizedDescriptionKey: "该 IPA 未加密，无需砸壳"])
        }

        // 2) 设备上必须已安装同 bundleID 的应用
        guard let installed = AppManager.scan().first(where: { $0.bundleID == summary.bundleID }) else {
            throw CocoaError(.fileReadUnknown, userInfo: [NSLocalizedDescriptionKey: "设备未安装 \(summary.bundleID)，砸壳需要运行中的进程"])
        }

        // 3) 复用内核砸壳核（工作目录用临时目录，dump 文件不落入输出目录）
        let dumpURL = try dumpCore(installed: installed, execName: summary.executableName, workDir: work, onLog: onLog, onProgress: onProgress)
        defer { try? FileManager.default.removeItem(at: dumpURL) }

        // 4) 重打包到暂存目录，再以 _decrypted 命名移入输出目录
        onLog("[dump] 解密完成，重打包…")
        let staging = work.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        let raw = try IpaService.repack(appDir: appDir, into: staging, executableOverride: dumpURL)
        let target = dir.appendingPathComponent(
            ipaURL.deletingPathExtension().lastPathComponent + "_decrypted.ipa"
        )
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: raw, to: target)
        return target
    }

    // MARK: - 公共核：拉起目标 → 定位进程 → 内核转储解密

    private static func dumpCore(
        installed: InstalledApp,
        execName: String,
        workDir: URL,
        onLog: @escaping (String) -> Void,
        onProgress: @escaping (Double) -> Void
    ) throws -> URL {
        guard isReady else {
            throw CocoaError(.fileReadUnknown, userInfo: [NSLocalizedDescriptionKey: "内核原语不可用：请先完成 Darksword 提权（App 重启后需重做）"])
        }
        let execPath = installed.bundleURL.appendingPathComponent(execName).path

        DarkswordBridge.setDumpLogBlock { msg in onLog(msg) }
        DarkswordBridge.setDumpProgressBlock { p in onProgress(p) }
        defer {
            DarkswordBridge.setDumpLogBlock(nil)
            DarkswordBridge.setDumpProgressBlock(nil)
        }

        // 1) 找目标进程；没有就拉起并等待
        var pid = DarkswordBridge.pid(ofProcess: execName)
        if pid <= 0 {
            onLog("[dump] 目标未运行，正在拉起 \(installed.bundleID) …")
            _ = DarkswordBridge.launchApp(installed.bundleID)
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
        let dumpURL = workDir.appendingPathComponent(".fm_dump_\(Int(Date().timeIntervalSince1970))")
        onLog("[dump] pid=\(pid)，开始转储解密…")
        let rc = DarkswordBridge.dumpBinary(execPath, processName: execName, outputPath: dumpURL.path)
        guard rc == 0, FileManager.default.fileExists(atPath: dumpURL.path) else {
            throw CocoaError(.fileReadUnknown, userInfo: [NSLocalizedDescriptionKey: "解密失败（code=\(rc)），详见日志"])
        }
        return dumpURL
    }
}
