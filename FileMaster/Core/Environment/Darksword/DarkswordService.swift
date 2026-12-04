import Foundation
import Darwin

// MARK: - Darksword 提权（基于 DarkSword kexploit）

/// 设备 / 系统兼容性门槛（与 lara 的 isunsupported 逻辑一致）：
/// iOS 16.0 - 26.0.x、非 A19/M5（iPhone18,*，MIE 缺陷）、无调试器附着。
enum DarkswordCompat {
    static func deviceMachine() -> String {
        var sysinfo = utsname()
        uname(&sysinfo)
        let mirror = Mirror(reflecting: sysinfo.machine)
        return mirror.children.reduce("") { id, element in
            guard let value = element.value as? Int8, value != 0 else { return id }
            return id + String(UnicodeScalar(UInt8(value)))
        }
    }

    static func hasMIE() -> Bool {
        deviceMachine().contains("iPhone18,")
    }

    static func isDebugged() -> Bool {
        var info = kinfo_proc()
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        var size = MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0 else { return false }
        let P_TRACED: Int32 = 0x00000800
        return (info.kp_proc.p_flag & P_TRACED) != 0
    }

    /// (是否支持, 原因说明)
    static func check() -> (Bool, String) {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        let machine = deviceMachine()
        if v.majorVersion < 16 || v.majorVersion > 26 {
            return (false, "需要 iOS 16.0 - 26.0.x，当前 \(v.majorVersion).\(v.minorVersion).\(v.patchVersion)")
        }
        if v.majorVersion == 26 && !(v.minorVersion == 0 && v.patchVersion <= 1) {
            return (false, "iOS 26 仅支持 26.0 - 26.0.1")
        }
        if hasMIE() {
            return (false, "\(machine) 为 A19/M5 设备（MIE），不支持")
        }
        if isDebugged() {
            return (false, "检测到调试器附着")
        }
        return (true, "\(machine) · iOS \(v.majorVersion).\(v.minorVersion).\(v.patchVersion)")
    }
}

/// 提权结果
enum DarkswordOutcome {
    case alreadyRoot
    case hybrid          // 混合模式：无沙盒 + mobile 身份（用户域全盘读写）
    case root            // 混合模式 + uid 0
    case partial         // 内核读写成功，但沙盒未解除
    case failed(String)  // 失败阶段说明
}

enum DarkswordService {
    /// 第一段：exploit + 越沙盒 → 混合模式。后台线程执行；日志/进度回调可能来自任意线程。
    static func attemptHybrid(
        onLog: @escaping (String) -> Void,
        onProgress: @escaping (Double) -> Void,
        completion: @escaping (DarkswordOutcome) -> Void
    ) {
        DispatchQueue.global(qos: .userInitiated).async {
            DarkswordBridge.setLogBlock { msg in onLog(msg) }
            DarkswordBridge.setProgressBlock { p in onProgress(p) }

            let code = DarkswordBridge.attemptHybrid()

            DarkswordBridge.setLogBlock(nil)
            DarkswordBridge.setProgressBlock(nil)

            let outcome: DarkswordOutcome
            switch code {
            case 10:  outcome = .alreadyRoot
            case 0:   outcome = .hybrid
            case -1:  outcome = .failed("内核缓存下载失败（无内置缓存且网络不可用；可在设置页导入内核缓存文件）")
            case -2:  outcome = .failed("exploit 失败（该版本/设备上竞态未命中）")
            case -3:  outcome = .failed("未能定位自身 proc")
            case -4:  outcome = .partial
            case -5:  outcome = .failed("内置内核缓存与当前设备/系统不匹配，请导入正确版本的 kernelcache")
            default:  outcome = .failed("未知结果：\(code)")
            }
            DispatchQueue.main.async { completion(outcome) }
        }
    }

    /// 第二段：升级为 root（换 launchd ucred）。
    static func elevateToRoot(
        onLog: @escaping (String) -> Void,
        completion: @escaping (DarkswordOutcome) -> Void
    ) {
        DispatchQueue.global(qos: .userInitiated).async {
            DarkswordBridge.setLogBlock { msg in onLog(msg) }
            let code = DarkswordBridge.elevateToRoot()
            DarkswordBridge.setLogBlock(nil)
            let outcome: DarkswordOutcome = (code == 0) ? .root : .failed("提权为 root 失败，详见日志")
            DispatchQueue.main.async { completion(outcome) }
        }
    }
}
