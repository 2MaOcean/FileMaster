import Foundation
import Darwin

/// 交互式终端会话（pty + sh；越狱 / TrollStore 环境可用）
final class PTYSession {
    private var masterFD: Int32 = -1
    private var childPID: pid_t = 0
    private(set) var running = false
    /// 输出回调（原始文本，含 ANSI 转义序列）
    var onOutput: ((String) -> Void)?
    var onExit: (() -> Void)?

    /// 启动 sh；返回 nil 表示成功，否则为错误信息
    func start() -> String? {
        guard ProcessRunner.isAvailable() else {
            return "需要越狱 / TrollStore 环境（无法 spawn /bin/sh）"
        }
        let master = posix_openpt(O_RDWR | O_NOCTTY)
        guard master >= 0 else { return "posix_openpt 失败" }
        guard grantpt(master) == 0, unlockpt(master) == 0 else {
            close(master)
            return "grantpt/unlockpt 失败"
        }
        guard let slavePathPtr = ptsname(master) else {
            close(master)
            return "ptsname 失败"
        }
        let slavePath = String(cString: slavePathPtr)
        let slave = open(slavePath, O_RDWR)
        guard slave >= 0 else {
            close(master)
            return "打开从设备失败：\(slavePath)"
        }

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        posix_spawn_file_actions_adddup2(&actions, slave, 0)
        posix_spawn_file_actions_adddup2(&actions, slave, 1)
        posix_spawn_file_actions_adddup2(&actions, slave, 2)
        posix_spawn_file_actions_addclose(&actions, slave)

        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        // POSIX_SPAWN_SETSID = 0x400：让 sh 拥有独立会话与控制终端
        posix_spawnattr_setflags(&attr, 0x0400)

        var args: [UnsafeMutablePointer<CChar>?] = [strdup("/bin/sh"), strdup("-i"), nil]
        var pid: pid_t = 0
        let rc = posix_spawn(&pid, "/bin/sh", &actions, &attr, &args, environ)
        close(slave)
        posix_spawn_file_actions_destroy(&actions)
        posix_spawnattr_destroy(&attr)
        for p in args where p != nil { free(p) }
        guard rc == 0 else {
            close(master)
            return "spawn 失败（errno=\(rc)）"
        }

        masterFD = master
        childPID = pid
        running = true
        readLoop()
        return nil
    }

    private func readLoop() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self, self.masterFD >= 0 else { return }
            let buf = UnsafeMutablePointer<UInt8>.allocate(capacity: 8192)
            defer { buf.deallocate() }
            while self.running, self.masterFD >= 0 {
                let n = read(self.masterFD, buf, 8192)
                if n <= 0 { break }
                let text = String(decoding: UnsafeRawBufferPointer(start: buf, count: n), as: UTF8.self)
                self.onOutput?(text)
            }
            self.running = false
            self.onExit?()
        }
    }

    /// 写入一行（自动补 \n）
    func writeLine(_ text: String) {
        write(raw: text + "\n")
    }

    func write(raw text: String) {
        guard masterFD >= 0 else { return }
        let data = Data(text.utf8)
        data.withUnsafeBytes { ptr in
            guard let base = ptr.baseAddress else { return }
            _ = Darwin.write(masterFD, base, data.count)
        }
    }

    func stop() {
        running = false
        if childPID > 0 { kill(childPID, SIGKILL) }
        if masterFD >= 0 {
            close(masterFD)
            masterFD = -1
        }
    }
}
