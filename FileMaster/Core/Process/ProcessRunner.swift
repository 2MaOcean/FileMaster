import Foundation
import Darwin

/// 轻量命令执行器（对应 MT 终端的最小集）。
/// 沙盒 App 无法 spawn 进程，仅越狱 / TrollStore 环境可用。
enum ProcessRunner {
    static func isAvailable() -> Bool {
        FileManager.default.isExecutableFile(atPath: "/bin/sh")
            || FileManager.default.isExecutableFile(atPath: "/var/jb/bin/sh")
    }

    static func run(_ command: String, maxBytes: Int = 256 * 1024) -> String {
        let escaped = command.replacingOccurrences(of: "'", with: "'\\''")
        let full = "/bin/sh -c '\(escaped)'"
        guard let pipe = popen(full, "r") else {
            return "（无法启动 /bin/sh —— 需要越狱或 TrollStore 环境）"
        }
        defer { _ = pclose(pipe) }
        let buf = UnsafeMutablePointer<CChar>.allocate(capacity: 4096)
        defer { buf.deallocate() }
        var out = Data()
        while let line = fgets(buf, 4096, pipe) {
            out.append(line, count: strlen(line))
            if out.count > maxBytes {
                out.append(Data("…（输出截断）\n".utf8))
                break
            }
        }
        return String(decoding: out, as: UTF8.self)
    }
}
