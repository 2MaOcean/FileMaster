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
    case success          // uid 0 + 沙盒解除
    case partial          // 内核读写（+越沙盒）成功，root 未完成
    case failed(String)   // 失败阶段说明
}

enum DarkswordService {
    /// 后台线程执行完整提权链；日志/进度通过回调回传（可能来自任意线程）。
    static func attempt(
        onLog: @escaping (String) -> Void,
        onProgress: @escaping (Double) -> Void,
        completion: @escaping (DarkswordOutcome) -> Void
    ) {
        DispatchQueue.global(qos: .userInitiated).async {
            DarkswordBridge.setLogBlock { msg in onLog(msg) }
            DarkswordBridge.setProgressBlock { p in onProgress(p) }

            let code = DarkswordBridge.attempt()

            DarkswordBridge.setLogBlock(nil)
            DarkswordBridge.setProgressBlock(nil)

            let outcome: DarkswordOutcome
            switch code {
            case 10: outcome = .alreadyRoot
            case 0:  outcome = .success
            case 2, 3: outcome = .partial
            case -1: outcome = .failed("内核缓存下载/解析失败（需要网络，首次运行约几十 MB）")
            case -2: outcome = .failed("exploit 失败（该版本/设备上竞态未命中）")
            case -3: outcome = .failed("未能定位自身 proc")
            default: outcome = .failed("未知结果：\(code)")
            }
            DispatchQueue.main.async { completion(outcome) }
        }
    }
}
