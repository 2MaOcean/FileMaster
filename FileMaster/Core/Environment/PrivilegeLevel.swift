import Foundation

/// 运行环境权限级别（启动时检测一次）。
///
/// - root:     越狱环境（uid 0），全盘读写
/// - elevated: TrollStore 等无沙盒环境，能越过容器边界读写，但非 root
/// - sandbox:  普通签名环境，只能访问自身容器与用户授权目录
enum PrivilegeLevel: String {
    case root
    case elevated
    case sandbox

    static func detect() -> PrivilegeLevel {
        if getuid() == 0 { return .root }

        // 无沙盒特征：能读容器外路径 + 能在 /var/mobile 下建删临时文件
        let fm = FileManager.default
        let probeDir = "/var/mobile"
        let probeFile = probeDir + "/.fm_probe_\(getpid())"
        if fm.isReadableFile(atPath: "/Applications"),
           fm.createFile(atPath: probeFile, contents: Data()) {
            try? fm.removeItem(atPath: probeFile)
            return .elevated
        }
        return .sandbox
    }

    var label: String {
        switch self {
        case .root: return "Root（越狱 / Darksword 完全提权）"
        case .elevated: return "系统级（无沙盒混合模式）"
        case .sandbox: return "沙盒（受限模式）"
        }
    }

    var detail: String {
        switch self {
        case .root:
            return "以 root 运行，可读写整个文件系统（密封系统卷除外）。"
        case .elevated:
            return "无沙盒限制（TrollStore 安装或 Darksword 混合模式）：用户域（/var/mobile、应用包、数据容器）可读可写；root 专属路径受限，可在设置中升级。"
        case .sandbox:
            return "受系统沙盒限制：可管理本 App 容器与「文件」App 中授权的目录。"
        }
    }

    /// 沙盒模式下浏览器可用的起始目录。
    var homeDirectories: [URL] {
        let fm = FileManager.default
        switch self {
        case .root, .elevated:
            return [
                URL(fileURLWithPath: "/"),
                URL(fileURLWithPath: "/var/mobile"),
                URL(fileURLWithPath: "/Applications"),
            ]
        case .sandbox:
            var urls: [URL] = []
            if let doc = fm.urls(for: .documentDirectory, in: .userDomainMask).first {
                urls.append(doc)
            }
            return urls
        }
    }
}
