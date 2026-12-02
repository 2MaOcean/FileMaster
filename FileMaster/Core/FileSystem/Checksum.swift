import Foundation
import CryptoKit

/// 文件校验（MD5 / SHA1 / SHA256）
enum ChecksumService {
    static let maxBytes = 256 * 1024 * 1024

    static func hashes(for url: URL) throws -> (md5: String, sha1: String, sha256: String) {
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        guard size <= Int64(maxBytes) else {
            throw FileOpError.invalidName("文件超过 256MB，不做校验")
        }
        let data = try Data(contentsOf: url, options: [.alwaysMapped])
        let m = Insecure.MD5.hash(data: data)
        let s1 = Insecure.SHA1.hash(data: data)
        let s256 = SHA256.hash(data: data)
        return (hex(m), hex(s1), hex(s256))
    }

    private static func hex<D: Sequence>(_ digest: D) -> String where D.Element == UInt8 {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}
