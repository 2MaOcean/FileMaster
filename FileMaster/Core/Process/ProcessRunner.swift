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
        var pfds: [Int32] = [0, 0]
        guard pipe(&pfds) == 0 else {
            return "（创建管道失败）"
        }
        defer { close(pfds[0]) }

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        posix_spawn_file_actions_adddup2(&actions, pfds[1], STDOUT_FILENO)
        posix_spawn_file_actions_adddup2(&actions, pfds[1], STDERR_FILENO)
        posix_spawn_file_actions_addclose(&actions, pfds[0])
        posix_spawn_file_actions_addclose(&actions, pfds[1])

        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)

        var args: [UnsafeMutablePointer<CChar>?] = [
            strdup("/bin/sh"),
            strdup("-c"),
            strdup(command),
            nil,
        ]
        defer {
            for p in args where p != nil { free(p) }
            posix_spawn_file_actions_destroy(&actions)
            posix_spawnattr_destroy(&attr)
        }

        var pid: pid_t = 0
        let rc = posix_spawn(&pid, "/bin/sh", &actions, &attr, &args, environ)
        close(pfds[1]) // 父进程关闭写端，read 才能到 EOF

        guard rc == 0 else {
            return "（无法启动 /bin/sh —— 需要越狱或 TrollStore 环境，errno=\(rc)）"
        }

        var out = Data()
        let bufSize = 4096
        let buf = UnsafeMutablePointer<UInt8>.allocate(capacity: bufSize)
        defer { buf.deallocate() }
        while true {
            let n = read(pfds[0], buf, bufSize)
            if n <= 0 { break }
            out.append(buf, count: n)
            if out.count > maxBytes {
                out.append(Data("\n…（输出截断）\n".utf8))
                break
            }
        }

        var status: Int32 = 0
        waitpid(pid, &status, 0)
        let exited = (status & 0x7F) == 0
        let code = (status >> 8) & 0xFF
        if exited, code != 0 {
            out.append(Data("[exit \(code)]\n".utf8))
        }
        return String(decoding: out, as: UTF8.self)
    }
}
