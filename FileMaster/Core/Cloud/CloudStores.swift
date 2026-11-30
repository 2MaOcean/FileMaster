import Foundation
import AuthenticationServices
import UIKit

// MARK: - 网盘抽象（OneDrive 直连 / WebDAV / 文件 App 导入）

struct CloudItem: Identifiable, Hashable {
    /// 网盘内唯一标识（WebDAV=路径，OneDrive=item id）
    let id: String
    let name: String
    let isDir: Bool
    let size: Int64
}

protocol CloudStore: AnyObject {
    var id: String { get }
    var displayName: String { get }
    var symbol: String { get }
    var isConfigured: Bool { get }
    /// dir：根目录传 ""
    func list(dir: String) async throws -> [CloudItem]
    func download(_ item: CloudItem, to local: URL) async throws
    /// 上传 local 文件到远端目录 dir，命名 name
    func upload(local: URL, toDir: String, as name: String) async throws
}

// MARK: - WebDAV（坚果云 / Nextcloud / 群晖等）

final class WebDAVStore: CloudStore {
    let server: String
    let user: String
    let pass: String

    init(server: String, user: String, pass: String) {
        var s = server.trimmingCharacters(in: .whitespaces)
        if !s.hasSuffix("/") { s += "/" }
        self.server = s
        self.user = user
        self.pass = pass
    }

    var id: String { "webdav|\(server)|\(user)" }
    var displayName: String {
        URL(string: server)?.host ?? server
    }
    var symbol: String { "externaldrive.fill" }
    var isConfigured: Bool { !server.isEmpty && server.hasPrefix("http") }

    private func makeRequest(method: String, path: String, body: Data? = nil, headers: [String: String] = [:]) throws -> URLRequest {
        let clean = path.hasPrefix("/") ? String(path.dropFirst()) : path
        let encodedPath = clean.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? clean
        guard let url = URL(string: server + encodedPath) else {
            throw CloudError.badURL
        }
        var r = URLRequest(url: url)
        r.httpMethod = method
        r.timeoutInterval = 30
        let cred = Data("\(user):\(pass)".utf8).base64EncodedString()
        r.setValue("Basic \(cred)", forHTTPHeaderField: "Authorization")
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        r.httpBody = body
        return r
    }

    func list(dir: String) async throws -> [CloudItem] {
        let propfind = #"<?xml version="1.0"?><d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/><d:getcontentlength/></d:prop></d:propfind>"#
        let req = try makeRequest(method: "PROPFIND", path: dir,
                                  body: Data(propfind.utf8),
                                  headers: ["Depth": "1", "Content-Type": "application/xml"])
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, [200, 207].contains(http.statusCode) else {
            throw CloudError.http((resp as? HTTPURLResponse)?.statusCode ?? -1)
        }
        let parser = WebDAVXMLParser(baseDir: dir)
        parser.parse(data)
        return parser.items.sorted { ($0.isDir ? 0 : 1, $0.name) < ($1.isDir ? 0 : 1, $1.name) }
    }

    func download(_ item: CloudItem, to local: URL) async throws {
        let req = try makeRequest(method: "GET", path: item.id)
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
            throw CloudError.http((resp as? HTTPURLResponse)?.statusCode ?? -1)
        }
        try data.write(to: local, options: .atomic)
    }

    func upload(local: URL, toDir: String, as name: String) async throws {
        let dirClean = toDir.hasSuffix("/") && toDir.count > 1 ? String(toDir.dropLast()) : toDir
        let path = dirClean.isEmpty ? name : dirClean + "/" + name
        let data = try Data(contentsOf: local)
        var req = try makeRequest(method: "PUT", path: path, body: data)
        req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        let (_, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw CloudError.http((resp as? HTTPURLResponse)?.statusCode ?? -1)
        }
    }
}

/// WebDAV PROPFIND XML 解析
final class WebDAVXMLParser: NSObject, XMLParserDelegate {
    private(set) var items: [CloudItem] = []
    private let baseDir: String

    private var inHref = false
    private var inLength = false
    private var inCollection = false
    private var href = ""
    private var length = ""
    private var isCollection = false

    init(baseDir: String) {
        self.baseDir = baseDir
    }

    func parse(_ data: Data) {
        let p = XMLParser(data: data)
        p.delegate = self
        p.parse()
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        let tag = name.components(separatedBy: ":").last?.lowercased() ?? name
        switch tag {
        case "href": inHref = true; href = ""
        case "getcontentlength": inLength = true; length = ""
        case "collection": isCollection = true
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inHref { href += string }
        if inLength { length += string }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let tag = name.components(separatedBy: ":").last?.lowercased() ?? name
        switch tag {
        case "href": inHref = false
        case "getcontentlength": inLength = false
        case "response":
            let decoded = href.removingPercentEncoding ?? href
            // 取相对路径
            let comps = decoded.split(separator: "/").map(String.init)
            let baseComps = ("/" + baseDir).split(separator: "/").map(String.init)
            guard comps.count > baseComps.count else {
                isCollection = false
                return
            }
            let rel = comps[baseComps.count...].joined(separator: "/")
            if !rel.isEmpty {
                items.append(CloudItem(id: "/" + rel,
                                       name: comps.last ?? "",
                                       isDir: isCollection,
                                       size: Int64(length) ?? 0))
            }
            isCollection = false
        default: break
        }
    }
}

// MARK: - OneDrive（Microsoft Graph，client_id 在设置页填入）

final class OneDriveStore: CloudStore {
    static let shared = OneDriveStore()

    static let redirectURI = "filemaster://auth"
    static let scope = "Files.ReadWrite.All offline_access user.read"
    /// /consumers = 个人 Microsoft 账户租户（登录页即 live.com 个人账户界面，token 可调 Graph）。
    /// 如需支持工作/学校账户，改回 /common。
    static let tokenURL = "https://login.microsoftonline.com/consumers/oauth2/v2.0/token"
    static let authorizeURL = "https://login.microsoftonline.com/consumers/oauth2/v2.0/authorize"
    static let graph = "https://graph.microsoft.com/v1.0"

    private(set) var accountLabel: String = "OneDrive"

    var clientID: String {
        UserDefaults.standard.string(forKey: "cloud.onedrive.client_id") ?? ""
    }

    var id: String { "onedrive" }
    var displayName: String { accountLabel }
    var symbol: String { "cloud.fill" }
    var isConfigured: Bool { !clientID.isEmpty && Keychain.get("onedrive.refresh") != nil }

    func logout() {
        Keychain.delete("onedrive.access")
        Keychain.delete("onedrive.refresh")
        Keychain.delete("onedrive.expires")
    }

    // MARK: OAuth

    @MainActor
    func login() async -> Bool {
        guard !clientID.isEmpty else { return false }
        var comps = URLComponents(string: Self.authorizeURL)!
        comps.queryItems = [
            .init(name: "client_id", value: clientID),
            .init(name: "response_type", value: "code"),
            .init(name: "redirect_uri", value: Self.redirectURI),
            .init(name: "scope", value: Self.scope),
            .init(name: "response_mode", value: "query"),
        ]
        return await withCheckedContinuation { cont in
            let session = ASWebAuthenticationSession(url: comps.url!, callbackURLScheme: "filemaster") { callback, error in
                guard error == nil, let callback,
                      let code = URLComponents(url: callback, resolvingAgainstBaseURL: false)?
                      .queryItems?.first(where: { $0.name == "code" })?.value else {
                    cont.resume(returning: false)
                    return
                }
                Task {
                    do {
                        _ = try await self.exchange(code: code)
                        cont.resume(returning: true)
                    } catch {
                        cont.resume(returning: false)
                    }
                }
            }
            session.presentationContextProvider = WindowAnchor.shared
            session.start()
        }
    }

    private func exchange(code: String) async throws {
        var req = URLRequest(url: URL(string: Self.tokenURL)!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let body = [
            "client_id": clientID,
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": Self.redirectURI,
        ]
        req.httpBody = formEncode(body)
        let (data, _) = try await URLSession.shared.data(for: req)
        try storeToken(from: data)
    }

    private func refresh() async throws {
        guard let rt = Keychain.get("onedrive.refresh") else { throw CloudError.notLoggedIn }
        var req = URLRequest(url: URL(string: Self.tokenURL)!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let body = [
            "client_id": clientID,
            "grant_type": "refresh_token",
            "refresh_token": rt,
            "scope": Self.scope,
        ]
        req.httpBody = formEncode(body)
        let (data, _) = try await URLSession.shared.data(for: req)
        try storeToken(from: data)
    }

    private func formEncode(_ dict: [String: String]) -> Data {
        let s = dict.map { k, v in
            "\(k.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? k)=\(v.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? v)"
        }.joined(separator: "&")
        return Data(s.utf8)
    }

    private func storeToken(from data: Data) throws {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let access = json["access_token"] as? String else {
            throw CloudError.badResponse
        }
        Keychain.set(access, forKey: "onedrive.access")
        if let refresh = json["refresh_token"] as? String {
            Keychain.set(refresh, forKey: "onedrive.refresh")
        }
        let expiresIn = (json["expires_in"] as? NSNumber)?.doubleValue ?? 3600
        Keychain.set(String(Date().addingTimeInterval(expiresIn - 120).timeIntervalSince1970), forKey: "onedrive.expires")
        if let user = json["user_id"] as? String {
            accountLabel = "OneDrive (\(user.prefix(6))…)"
        }
    }

    private func ensureToken() async throws -> String {
        if let access = Keychain.get("onedrive.access"),
           let expText = Keychain.get("onedrive.expires"),
           Date().timeIntervalSince1970 < Double(expText) ?? 0 {
            return access
        }
        try await refresh()
        guard let access = Keychain.get("onedrive.access") else { throw CloudError.notLoggedIn }
        return access
    }

    // MARK: 文件操作

    private func authedGET(_ urlString: String) async throws -> Data {
        let tok = try await ensureToken()
        var req = URLRequest(url: URL(string: urlString)!)
        req.setValue("Bearer \(tok)", forHTTPHeaderField: "Authorization")
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
            throw CloudError.http((resp as? HTTPURLResponse)?.statusCode ?? -1)
        }
        return data
    }

    func list(dir: String) async throws -> [CloudItem] {
        let key = dir.isEmpty ? "root" : dir
        let data = try await authedGET("\(Self.graph)/me/drive/items/\(key)/children")
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let values = json["value"] as? [[String: Any]] else {
            throw CloudError.badResponse
        }
        return values.compactMap { v in
            guard let id = v["id"] as? String, let name = v["name"] as? String else { return nil }
            return CloudItem(id: id, name: name,
                             isDir: v["folder"] != nil,
                             size: (v["size"] as? NSNumber)?.int64Value ?? 0)
        }.sorted { ($0.isDir ? 0 : 1, $0.name) < ($1.isDir ? 0 : 1, $1.name) }
    }

    func download(_ item: CloudItem, to local: URL) async throws {
        let meta = try await authedGET("\(Self.graph)/me/drive/items/\(item.id)")
        guard let json = try? JSONSerialization.jsonObject(with: meta) as? [String: Any],
              let dl = json["@microsoft.graph.downloadUrl"] as? String else {
            throw CloudError.badResponse
        }
        let (data, resp) = try await URLSession.shared.data(for: URLRequest(url: URL(string: dl)!))
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
            throw CloudError.http((resp as? HTTPURLResponse)?.statusCode ?? -1)
        }
        try data.write(to: local, options: .atomic)
    }

    func upload(local: URL, toDir: String, as name: String) async throws {
        let tok = try await ensureToken()
        let parent = toDir.isEmpty ? "root" : toDir
        let urlStr = "\(Self.graph)/me/drive/items/\(parent):/\(name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name):/content"
        var req = URLRequest(url: URL(string: urlStr)!)
        req.httpMethod = "PUT"
        req.setValue("Bearer \(tok)", forHTTPHeaderField: "Authorization")
        req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        req.httpBody = try Data(contentsOf: local)
        let (_, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw CloudError.http((resp as? HTTPURLResponse)?.statusCode ?? -1)
        }
    }
}

// MARK: - OAuth 弹窗锚点

final class WindowAnchor: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = WindowAnchor()

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.isKeyWindow } ?? ASPresentationAnchor()
    }
}

// MARK: - 错误

enum CloudError: LocalizedError {
    case badURL
    case badResponse
    case http(Int)
    case notLoggedIn

    var errorDescription: String? {
        switch self {
        case .badURL: return "地址无效"
        case .badResponse: return "响应解析失败"
        case .http(let code): return "服务器返回 \(code)"
        case .notLoggedIn: return "尚未登录"
        }
    }
}
