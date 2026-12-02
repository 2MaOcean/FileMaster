import Foundation
import Network

// MARK: - FTP 客户端（被动模式；明文协议，FTPS 暂不支持）

enum FTPError: LocalizedError {
    case timeout
    case server(String)
    case dataFailed

    var errorDescription: String? {
        switch self {
        case .timeout: return "FTP 响应超时"
        case .server(let t): return "FTP 服务器：\(t)"
        case .dataFailed: return "数据连接失败"
        }
    }
}

struct FTPItem {
    let name: String
    let path: String
    let isDir: Bool
    let size: Int64
}

/// FTP 连接：每次操作独立连接（无状态，简单可靠）
final class FTPConnection {
    private let host: String
    private let port: UInt16
    private let user: String
    private let pass: String
    private var control: NWConnection?
    private let queue = DispatchQueue(label: "ftp.control")

    init(host: String, port: UInt16 = 21, user: String, pass: String) {
        self.host = host
        self.port = port
        self.user = user
        self.pass = pass
    }

    // MARK: - 基础

    func connect() async throws {
        let c = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port) ?? 21, using: .tcp)
        control = c
        try await withCheckedThrowingContinuation { cont in
            c.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    c.stateUpdateHandler = nil
                    cont.resume()
                case .failed(let e):
                    cont.resume(throwing: e)
                case .cancelled:
                    cont.resume(throwing: CloudError.badResponse)
                default:
                    break
                }
            }
            c.start(queue: queue)
        }
        let greeting = try await readResponse()
        guard greeting.code == 220 else { throw FTPError.server(greeting.text) }
        let userResp = try await cmd("USER \(user)", expect: [230, 331])
        if userResp.code == 331 {
            _ = try await cmd("PASS \(pass)", expect: [230])
        }
    }

    func disconnect() {
        if let c = control {
            try? c.send(content: Data("QUIT\r\n".utf8), contentContext: .defaultMessage, isComplete: true, completion: .contentProcessed { _ in })
            c.cancel()
        }
        control = nil
    }

    private func sendLine(_ line: String) async throws {
        guard let c = control else { throw FTPError.dataFailed }
        let payload = Data((line + "\r\n").utf8)
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            c.send(content: payload, contentContext: .defaultMessage, isComplete: true, completion: .contentProcessed { error in
                if let error { cont.resume(throwing: error) } else { cont.resume() }
            })
        }
    }

    /// 读一条完整响应（多行响应终止于 "\r\nDDD "）
    private func readResponse() async throws -> (code: Int, text: String) {
        var buffer = Data()
        let deadline = Date().addingTimeInterval(20)
        while true {
            if Date() > deadline { throw FTPError.timeout }
            let s = String(decoding: buffer, as: UTF8.self)
            if isComplete(s) {
                let lines = s.components(separatedBy: "\r\n").filter { !$0.isEmpty }
                let last = lines.last ?? s
                let code = Int(last.prefix(3)) ?? 0
                return (code, s)
            }
            let chunk = try await receiveOnce()
            buffer += chunk
        }
    }

    private func isComplete(_ s: String) -> Bool {
        // 找到以 "DDD "（数字+空格）开头的行即为终止行
        for line in s.components(separatedBy: "\r\n") {
            if line.count >= 4,
               let first3 = Int(line.prefix(3)),
               line.dropFirst(3).hasPrefix(" ") {
                _ = first3
                return true
            }
        }
        return false
    }

    private func receiveOnce() async throws -> Data {
        guard let c = control else { throw FTPError.dataFailed }
        return try await withCheckedThrowingContinuation { cont in
            c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, error in
                if let error {
                    cont.resume(throwing: error)
                } else if let data {
                    cont.resume(returning: data)
                } else if isComplete {
                    cont.resume(throwing: FTPError.dataFailed)
                } else {
                    cont.resume(returning: Data())
                }
            }
        }
    }

    private func cmd(_ command: String, expect: [Int]) async throws -> (code: Int, text: String) {
        try await sendLine(command)
        let r = try await readResponse()
        guard expect.contains(r.code) else { throw FTPError.server(r.text) }
        return r
    }

    // MARK: - 数据连接（PASV）

    private func pasv() async throws -> (host: String, port: UInt16) {
        let r = try await cmd("PASV", expect: [227])
        guard let open = r.text.range(of: "("),
              let close = r.text.range(of: ")", options: .backwards) else {
            throw FTPError.server(r.text)
        }
        let nums = r.text[open.upperBound..<close.lowerBound]
            .split(separator: ",")
            .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard nums.count == 6 else { throw FTPError.server(r.text) }
        let host = nums[0...3].map(String.init).joined(separator: ".")
        let port = UInt16(nums[4]) * 256 + UInt16(nums[5])
        return (host, port)
    }

    private func dataConnection(_ host: String, _ port: UInt16) async throws -> NWConnection {
        let c = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port) ?? 20, using: .tcp)
        try await withCheckedThrowingContinuation { cont in
            c.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    c.stateUpdateHandler = nil
                    cont.resume()
                case .failed(let e):
                    cont.resume(throwing: e)
                case .cancelled:
                    cont.resume(throwing: CloudError.badResponse)
                default:
                    break
                }
            }
            c.start(queue: DispatchQueue(label: "ftp.data"))
        }
        return c
    }

    private func readAllData(_ conn: NWConnection, deadlineSeconds: Double = 20) async throws -> Data {
        var out = Data()
        let deadline = Date().addingTimeInterval(deadlineSeconds)
        while true {
            if Date() > deadline { break }
            let (data, isComplete, _, error) = try await receiveData(conn)
            if let data { out += data }
            if isComplete || error != nil || (data == nil && out.isEmpty) { break }
        }
        conn.cancel()
        return out
    }

    private func receiveData(_ conn: NWConnection) async throws -> (Data?, Bool, Bool, Error?) {
        try await withCheckedThrowingContinuation { cont in
            conn.receive(minimumIncompleteLength: 1, maximumLength: 262_144) { data, _, isComplete, error in
                cont.resume(returning: (data, isComplete, error != nil, error))
            }
        }
    }

    private func sendData(_ conn: NWConnection, _ data: Data) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            conn.send(content: data, contentContext: .defaultMessage, isComplete: true, completion: .contentProcessed { error in
                if let error { cont.resume(throwing: error) } else { cont.resume() }
            })
        }
    }

    // MARK: - 操作

    func list(_ path: String) async throws -> [FTPItem] {
        let (dh, dp) = try await pasv()
        let conn = try await dataConnection(dh, dp)
        _ = try await cmd("TYPE I", expect: [200])
        let target = path.isEmpty ? "." : path
        _ = try await cmd("LIST \(target)", expect: [125, 150])
        let data = try await readAllData(conn)
        _ = try await readResponse() // 226
        return FTPListParser.parse(String(decoding: data, as: UTF8.self), baseDir: path)
    }

    func download(_ path: String, to dest: URL) async throws {
        let (dh, dp) = try await pasv()
        let conn = try await dataConnection(dh, dp)
        _ = try await cmd("TYPE I", expect: [200])
        _ = try await cmd("RETR \(path)", expect: [125, 150])
        let data = try await readAllData(conn, deadlineSeconds: 120)
        _ = try await readResponse()
        guard !data.isEmpty else { throw FTPError.dataFailed }
        try data.write(to: dest, options: .atomic)
    }

    func upload(from local: URL, as remotePath: String) async throws {
        let data = try Data(contentsOf: local)
        let (dh, dp) = try await pasv()
        let conn = try await dataConnection(dh, dp)
        _ = try await cmd("TYPE I", expect: [200])
        _ = try await cmd("STOR \(remotePath)", expect: [125, 150])
        try await sendData(conn, data)
        conn.cancel()
        _ = try await readResponse()
    }
}

/// UNIX ls -l 风格 LIST 输出解析
enum FTPListParser {
    static func parse(_ text: String, baseDir: String) -> [FTPItem] {
        var result: [FTPItem] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.count > 10 else { continue }
            let parts = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            guard parts.count >= 6 else { continue }
            let isDir = parts[0].hasPrefix("d")
            let size = Int64(parts[4]) ?? 0
            // 名字：第 9 字段起（可含空格）
            guard let firstIdx = line.range(of: parts[8]) else { continue }
            let name = String(line[firstIdx.lowerBound...]).trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, name != ".", name != ".." else { continue }
            let path = baseDir.isEmpty ? name : baseDir + "/" + name
            result.append(FTPItem(name: name, path: path, isDir: isDir, size: size))
        }
        return result.sorted { ($0.isDir ? 0 : 1, $0.name) < ($1.isDir ? 0 : 1, $1.name) }
    }
}

// MARK: - CloudStore 适配（直接进网盘 UI）

final class FTPStore: CloudStore {
    let host: String
    let port: UInt16
    let user: String
    let pass: String

    init(host: String, port: UInt16 = 21, user: String, pass: String) {
        self.host = host
        self.port = port
        self.user = user
        self.pass = pass
    }

    var id: String { "ftp|\(host):\(port)|\(user)" }
    var displayName: String { host }
    var symbol: String { "network" }
    var isConfigured: Bool { !host.isEmpty }

    func list(dir: String) async throws -> [CloudItem] {
        let c = FTPConnection(host: host, port: port, user: user, pass: pass)
        try await c.connect()
        defer { c.disconnect() }
        let items = try await c.list(dir)
        return items.map { CloudItem(id: $0.path, name: $0.name, isDir: $0.isDir, size: $0.size) }
    }

    func download(_ item: CloudItem, to local: URL) async throws {
        let c = FTPConnection(host: host, port: port, user: user, pass: pass)
        try await c.connect()
        defer { c.disconnect() }
        try await c.download(item.id, to: local)
    }

    func upload(local: URL, toDir: String, as name: String) async throws {
        let c = FTPConnection(host: host, port: port, user: user, pass: pass)
        try await c.connect()
        defer { c.disconnect() }
        let dirClean = toDir.hasSuffix("/") && toDir.count > 1 ? String(toDir.dropLast()) : toDir
        let remote = dirClean.isEmpty ? name : dirClean + "/" + name
        try await c.upload(from: local, as: remote)
    }
}

// MARK: - FTP 账号存取

struct FTPAccount: Codable, Identifiable, Hashable {
    let name: String
    let host: String
    let port: Int
    let user: String
    var id: String { "\(host):\(port)|\(user)" }
}

enum FTPAccountStore {
    static let key = "cloud.ftp.accounts"

    static func all() -> [FTPAccount] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let list = try? JSONDecoder().decode([FTPAccount].self, from: data) else {
            return []
        }
        return list
    }

    static func save(_ list: [FTPAccount]) {
        if let data = try? JSONEncoder().encode(list) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    static func password(for account: FTPAccount) -> String? {
        Keychain.get("ftp.pass|\(account.id)")
    }
}
