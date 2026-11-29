import Foundation

// MARK: - 文件比较（对应 MT 的二进制/文本比较，简化实现）

enum DiffService {
    struct Result {
        let identical: Bool
        let firstDiffOffset: Int?
        let leftByte: UInt8?
        let rightByte: UInt8?
        let summary: String
        let lineDiffs: [LineDiff]?
        let truncated: Bool
    }

    struct LineDiff: Identifiable {
        enum Kind { case same, add, remove, change }
        let id = UUID()
        let kind: Kind
        let leftNo: Int?
        let rightNo: Int?
        let leftText: String?
        let rightText: String?
    }

    static let maxDiffLines = 400

    static func looksTextual(_ data: Data) -> Bool {
        let probe = data.prefix(4096)
        return !probe.contains(0)
    }

    static func compare(aURL: URL, bURL: URL) -> Result? {
        guard let da = try? Data(contentsOf: aURL, options: [.alwaysMapped]),
              let db = try? Data(contentsOf: bURL, options: [.alwaysMapped]) else {
            return nil
        }
        if da == db {
            return Result(identical: true, firstDiffOffset: nil, leftByte: nil, rightByte: nil,
                          summary: "两个文件完全相同（\(ByteCountFormatter.string(fromByteCount: Int64(da.count), countStyle: .file))）",
                          lineDiffs: nil, truncated: false)
        }
        // 首个差异与尾部公共区
        let n = min(da.count, db.count)
        var off = 0
        while off < n, da[da.startIndex + off] == db[db.startIndex + off] { off += 1 }
        let leftByte: UInt8? = off < da.count ? da[da.startIndex + off] : nil
        let rightByte: UInt8? = off < db.count ? db[db.startIndex + off] : nil

        let textual = looksTextual(da) && looksTextual(db)
        var lineDiffs: [LineDiff]?
        var truncated = false
        if textual {
            let aText = String(decoding: da, as: UTF8.self)
            let bText = String(decoding: db, as: UTF8.self)
            let (diffs, tr) = lineDiff(aText, bText)
            lineDiffs = diffs
            truncated = tr
        }
        let summary = textual
            ? "文本内容不同（A \(da.count) B，B \(db.count) B，首个差异 @ 0x\(String(off, radix: 16))）"
            : "二进制不同（A \(da.count) B，B \(db.count) B，首个差异 @ 0x\(String(off, radix: 16))：\(leftByte.map { String($0, radix: 16) } ?? "EOF") vs \(rightByte.map { String($0, radix: 16) } ?? "EOF")）"
        return Result(identical: false, firstDiffOffset: off, leftByte: leftByte, rightByte: rightByte,
                      summary: summary, lineDiffs: lineDiffs, truncated: truncated)
    }

    /// 前缀/后缀对齐 + 中段逐行配对的近似 diff（非最小编辑距离，够用）
    static func lineDiff(_ a: String, _ b: String) -> ([LineDiff], Bool) {
        let la = a.components(separatedBy: .newlines)
        let lb = b.components(separatedBy: .newlines)
        var pre = 0
        while pre < min(la.count, lb.count), la[pre] == lb[pre] { pre += 1 }
        var suf = 0
        while suf < min(la.count, lb.count) - pre,
              la[la.count - 1 - suf] == lb[lb.count - 1 - suf] { suf += 1 }

        var result: [LineDiff] = []
        if pre > 0 {
            result.append(LineDiff(kind: .same, leftNo: nil, rightNo: nil,
                                   leftText: "…前 \(pre) 行相同…", rightText: nil))
        }
        let midA = Array(la[pre..<(la.count - suf)])
        let midB = Array(lb[pre..<(lb.count - suf)])
        let pairs = max(midA.count, midB.count)
        var truncated = false
        for i in 0..<pairs {
            if result.count > maxDiffLines {
                truncated = true
                result.append(LineDiff(kind: .same, leftNo: nil, rightNo: nil,
                                       leftText: "…差异过多，仅显示前 \(maxDiffLines) 行…", rightText: nil))
                break
            }
            let l = i < midA.count ? midA[i] : nil
            let r = i < midB.count ? midB[i] : nil
            let kind: LineDiff.Kind = l == nil ? .add : (r == nil ? .remove : (l == r ? .same : .change))
            result.append(LineDiff(
                kind: kind,
                leftNo: l != nil ? pre + i + 1 : nil,
                rightNo: r != nil ? pre + i + 1 : nil,
                leftText: l, rightText: r))
        }
        if suf > 0 {
            result.append(LineDiff(kind: .same, leftNo: nil, rightNo: nil,
                                   leftText: "…后 \(suf) 行相同…", rightText: nil))
        }
        return (result, truncated)
    }
}
