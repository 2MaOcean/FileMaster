import Foundation
import Network
import Darwin

/// 局域网 HTTP 文件共享（对应 MT 的「远程管理」，浏览器浏览/下载/PUT 上传）
final class LANFileServer {
    static let shared = LANFileServer()

    private var listener: NWListener?
    private(set) var root: URL = FileManager.default.temporaryDirectory
    private(set) var isRunning = false
    private(set) var port: UInt16 = 8391
    var onLog: ((String) -> Void)?

    func start(root: URL, port: UInt16) -> String? {
        stop()
        self.root = root
        self.port = port
        guard let p = NWEndpoint.Port(rawValue: port),
              let l = try? NWListener(using: .tcp, on: p) else {
            return "端口不可用"
        }
        listener = l
        l.newConnectionHandler = { [weak self] conn in
            self?.handle(conn)
        }
        l.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                self?.isRunning = true
                self?.log("就绪：端口 \(port)")
            case .failed(let e):
                self?.log("监听失败：\(e)")
                self?.stop()
            case .cancelled:
                self?.isRunning = false
            default:
                break
            }
        }
        l.start(queue: .global(qos: .utility))
        return nil
    }

    func stop() {
        listener?.cancel()
        listener = nil
        isRunning = false
    }

    private func log(_ s: String) {
        DispatchQueue.main.async { self.onLog?(s) }
    }

    static func localIP() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0 else { return nil }
        defer { freeifaddrs(ifaddr) }
        var ptr = ifaddr
        while let a = ptr {
            if let sa = a.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) {
                let name = String(cString: a.pointee.ifa_name)
                if name == "en0" || name.hasPrefix("en") {
                    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                        return String(cString: host)
                    }
                }
            }
            ptr = a.pointee.ifa_next
        }
        return nil
    }

    // MARK: - 连接处理

    private func handle(_ conn: NWConnection) {
        conn.start(queue: .global(qos: .utility))
        receiveHeader(conn, buffer: Data())
    }

    private func receiveHeader(_ conn: NWConnection, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            guard let self else { return }
            var buf = buffer
            if let data { buf += data }
            if let range = buf.range(of: Data("\r\n\r\n".utf8)) {
                let header = String(data: buf[buf.startIndex..<range.lowerBound], encoding: .utf8) ?? ""
                self.processHeader(conn, header: header, body: Data(buf[range.upperBound...]))
            } else if done || error != nil || buf.count > 1_048_576 {
                conn.cancel()
            } else {
                self.receiveHeader(conn, buffer: buf)
            }
        }
    }

    private func processHeader(_ conn: NWConnection, header: String, body: Data) {
        let first = header.split(separator: "\r\n").first.map(String.init) ?? ""
        let parts = first.split(separator: " ").map(String.init)
        guard parts.count >= 2 else {
            respond(conn, status: "400 Bad Request", contentType: "text/plain; charset=utf-8", body: Data("bad request".utf8))
            return
        }
        let method = parts[0]
        let rawPath = parts[1]

        var contentLength = 0
        for line in header.split(separator: "\r\n").dropFirst() {
            let kv = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if kv.count == 2, kv[0].lowercased() == "content-length" {
                contentLength = Int(kv[1]) ?? 0
            }
        }

        guard let comps = URLComponents(string: rawPath.isEmpty ? "/" : rawPath) else {
            respond(conn, status: "400 Bad Request", contentType: "text/plain; charset=utf-8", body: Data("bad url".utf8))
            return
        }
        let route = comps.path
        let queryP = comps.queryItems?.first(where: { $0.name == "p" })?.value ?? ""

        switch (method, route) {
        case ("GET", "/"), ("GET", "/index.html"):
            listDirectory(conn, relative: queryP)
        case ("GET", "/d"):
            download(conn, relative: queryP)
        case ("PUT", "/u"):
            receiveBody(conn, header: header, acc: body, need: contentLength, relative: queryP)
        default:
            respond(conn, status: "404 Not Found", contentType: "text/plain; charset=utf-8", body: Data("not found".utf8))
        }
    }

    private func receiveBody(_ conn: NWConnection, header: String, acc: Data, need: Int, relative: String) {
        guard need <= 300 * 1024 * 1024 else {
            respond(conn, status: "413 Payload Too Large", contentType: "text/plain; charset=utf-8", body: Data("文件过大（上限 300MB）".utf8))
            return
        }
        if acc.count >= need {
            finishUpload(conn, relative: relative, body: Data(acc.prefix(need)))
            return
        }
        conn.receive(minimumIncompleteLength: 1, maximumLength: 262_144) { [weak self] data, _, done, error in
            guard let self else { return }
            var buf = acc
            if let data { buf += data }
            if done || error != nil {
                self.finishUpload(conn, relative: relative, body: buf)
            } else {
                self.receiveBody(conn, header: header, acc: buf, need: need, relative: relative)
            }
        }
    }

    private func finishUpload(_ conn: NWConnection, relative: String, body: Data) {
        let target = resolve(relative)
        guard isInsideRoot(target) else {
            respond(conn, status: "403 Forbidden", contentType: "text/plain; charset=utf-8", body: Data("路径越界".utf8))
            return
        }
        do {
            try body.write(to: target, options: .atomic)
            log("上传：\(target.lastPathComponent)（\(body.count) B）")
            respond(conn, status: "200 OK", contentType: "text/plain; charset=utf-8", body: Data("ok".utf8))
        } catch {
            respond(conn, status: "500 Internal Server Error", contentType: "text/plain; charset=utf-8", body: Data("写入失败".utf8))
        }
    }

    private func listDirectory(_ conn: NWConnection, relative: String) {
        let dir = resolve(relative)
        guard isInsideRoot(dir), dir.hasDirectoryPath else {
            respond(conn, status: "404 Not Found", contentType: "text/plain; charset=utf-8", body: Data("not found".utf8))
            return
        }
        let items = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey], options: [])) ?? []
        var rows = ""
        if !relative.isEmpty {
            let parent = (relative as NSString).deletingLastPathComponent
            rows += "<li><a href=\"/?p=\(enc(parent))\">📁 ../</a></li>"
        }
        for item in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let rel = relative.isEmpty ? item.lastPathComponent : relative + "/" + item.lastPathComponent
            let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            let name = esc(item.lastPathComponent)
            if isDir {
                rows += "<li><a href=\"/?p=\(enc(rel))\">📁 \(name)</a></li>"
            } else {
                let size = (try? item.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
                rows += "<li><a href=\"/d?p=\(enc(rel))\">📄 \(name)</a> <span class=s>\(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))</span></li>"
            }
        }
        let cur = relative.isEmpty ? "/" : "/" + relative
        let html = """
        <!doctype html><meta charset=utf-8><meta name=viewport content="width=device-width,initial-scale=1">
        <title>FileMaster 共享</title><style>body{font-family:-apple-system;max-width:680px;margin:24px auto;padding:0 12px}li{margin:6px 0}.s{color:#888;font-size:12px;margin-left:8px}button{padding:6px 14px}#f{margin-right:8px}</style>
        <h3>\(esc(cur))</h3><ul>\(rows)</ul>
        <hr><input id=f type=file><button onclick=up()>上传到当前目录</button> <span id=msg></span>
        <script>const CUR='\(js(relative))';function up(){const f=document.getElementById('f').files[0];if(!f)return;const m=document.getElementById('msg');m.textContent='上传中…';fetch('/u?p='+encodeURIComponent(CUR),{method:'PUT',body:f}).then(r=>{m.textContent=r.ok?'✓ 上传成功':'✗ 失败 '+r.status;if(r.ok)setTimeout(()=>location.reload(),600);});}</script>
        """
        respond(conn, status: "200 OK", contentType: "text/html; charset=utf-8", body: Data(html.utf8))
    }

    private func download(_ conn: NWConnection, relative: String) {
        let file = resolve(relative)
        guard isInsideRoot(file), FileManager.default.fileExists(atPath: file.path) else {
            respond(conn, status: "404 Not Found", contentType: "text/plain; charset=utf-8", body: Data("not found".utf8))
            return
        }
        guard let data = try? Data(contentsOf: file, options: [.alwaysMapped]), !data.isEmpty else {
            respond(conn, status: "500 Internal Server Error", contentType: "text/plain; charset=utf-8", body: Data("读取失败".utf8))
            return
        }
        let name = enc(file.lastPathComponent)
        let header = "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nContent-Length: \(data.count)\r\nContent-Disposition: attachment; filename*=UTF-8''\(name)\r\nConnection: close\r\n\r\n"
        conn.send(content: Data(header.utf8) + data, completion: .contentProcessed { [weak conn] _ in
            conn?.cancel()
        })
    }

    private func respond(_ conn: NWConnection, status: String, contentType: String, body: Data) {
        let header = "HTTP/1.1 \(status)\r\nContent-Type: \(contentType)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        conn.send(content: Data(header.utf8) + body, completion: .contentProcessed { [weak conn] _ in
            conn?.cancel()
        })
    }

    // MARK: - 路径

    private func resolve(_ relative: String) -> URL {
        var url = root
        for comp in relative.split(separator: "/") where comp != ".." && comp != "." {
            url.appendPathComponent(String(comp))
        }
        return url
    }

    private func isInsideRoot(_ url: URL) -> Bool {
        let p = url.standardizedFileURL.path
        let r = root.standardizedFileURL.path
        return p == r || p.hasPrefix(r + "/")
    }

    private func enc(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? s
    }

    private func js(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'")
    }

    private func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}
