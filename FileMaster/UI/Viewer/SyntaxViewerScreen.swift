import SwiftUI

// MARK: - 轻量语法高亮查看器（只读；跨行注释/字符串不支持，标注为简化实现）

enum SyntaxHighlighter {
    enum Lang: String {
        case none, swift, python, js, clike, shell, json
    }

    static func lang(for ext: String) -> Lang {
        switch ext.lowercased() {
        case "swift": return .swift
        case "py": return .python
        case "js", "ts": return .js
        case "c", "h", "cpp", "hpp", "m", "java", "kt": return .clike
        case "sh", "bash": return .shell
        case "json": return .json
        default: return .none
        }
    }

    private static func keywords(_ lang: Lang) -> Set<String> {
        switch lang {
        case .swift:
            return ["import", "func", "var", "let", "class", "struct", "enum", "if", "else", "guard", "for", "while", "return", "switch", "case", "default", "self", "init", "extension", "protocol", "public", "private", "static", "throw", "try", "catch", "async", "await"]
        case .python:
            return ["import", "from", "def", "class", "if", "elif", "else", "for", "while", "return", "try", "except", "finally", "with", "as", "lambda", "None", "True", "False", "self", "and", "or", "not", "in", "is"]
        case .js:
            return ["import", "export", "const", "let", "var", "function", "class", "if", "else", "for", "while", "return", "switch", "case", "default", "new", "this", "async", "await", "try", "catch", "throw", "typeof", "null", "undefined", "true", "false"]
        case .clike:
            return ["#include", "typedef", "struct", "class", "public", "private", "protected", "void", "int", "long", "float", "double", "char", "bool", "return", "if", "else", "for", "while", "switch", "case", "break", "continue", "new", "delete", "const", "static"]
        case .shell:
            return ["if", "then", "else", "fi", "for", "while", "do", "done", "case", "esac", "function", "return", "export", "local", "echo", "exit"]
        case .json:
            return ["true", "false", "null"]
        case .none:
            return []
        }
    }

    typealias Seg = (text: String, color: UIColor)

    /// 行级高亮：输出着色片段（字符串/注释/关键字/数字/普通）
    static func segments(_ line: String, lang: Lang) -> [Seg] {
        guard lang != .none, !line.isEmpty else {
            return [(line.isEmpty ? " " : line, UIColor.secondaryLabel)]
        }
        let kw = keywords(lang)
        let chars = Array(line)
        var segs: [Seg] = []
        var plain = ""

        var commentAt = -1
        switch lang {
        case .swift, .js, .clike:
            if let r = line.range(of: "//") {
                commentAt = line.distance(from: line.startIndex, to: r.lowerBound)
            }
        case .python, .shell:
            if let r = line.range(of: "#") {
                commentAt = line.distance(from: line.startIndex, to: r.lowerBound)
            }
        default:
            break
        }

        var i = 0
        while i < chars.count {
            if commentAt >= 0, i >= commentAt {
                if !plain.isEmpty { segs.append((plain, UIColor.label)); plain = "" }
                segs.append((String(chars[commentAt...]), UIColor.systemGreen))
                return segs
            }
            let c = chars[i]
            if c == "\"" || c == "'" {
                if !plain.isEmpty { segs.append((plain, UIColor.label)); plain = "" }
                var j = i + 1
                while j < chars.count, chars[j] != c {
                    if chars[j] == "\\" { j += 1 }
                    j += 1
                }
                let end = min(j + 1, chars.count)
                segs.append((String(chars[i..<end]), UIColor.systemRed))
                i = end
                continue
            }
            if c.isNumber {
                if !plain.isEmpty { segs.append((plain, UIColor.label)); plain = "" }
                var j = i
                while j < chars.count, chars[j].isNumber || chars[j] == "." { j += 1 }
                segs.append((String(chars[i..<j]), UIColor.systemOrange))
                i = j
                continue
            }
            if c.isLetter || c == "_" {
                if !plain.isEmpty { segs.append((plain, UIColor.label)); plain = "" }
                var j = i
                while j < chars.count, chars[j].isLetter || chars[j] == "_" || chars[j].isNumber { j += 1 }
                let word = String(chars[i..<j])
                if kw.contains(word) {
                    segs.append((word, UIColor.systemIndigo))
                } else {
                    segs.append((word, UIColor.label))
                }
                i = j
                continue
            }
            plain.append(c)
            i += 1
        }
        if !plain.isEmpty { segs.append((plain, UIColor.label)) }
        if segs.isEmpty { segs.append((" ", UIColor.secondaryLabel)) }
        return segs
    }

    static func attributedLine(_ line: String, lang: Lang) -> AttributedString {
        var out = AttributedString()
        for seg in segments(line, lang: lang) {
            var part = AttributedString(seg.text)
            part.foregroundColor = seg.color
            out += part
        }
        return out
    }
}

struct SyntaxViewerScreen: View {
    let item: FileItem
    @Environment(\.presentationMode) private var presentationMode

    @State private var lines: [AttributedString] = []
    @State private var lang: SyntaxHighlighter.Lang = .none
    @State private var failed = false
    @State private var showEditor = false
    @State private var lineCount = 0
    @State private var truncated = false

    private let maxBytes = 1024 * 1024
    private let maxLines = 5000

    var body: some View {
        NavigationView {
            Group {
                if failed {
                    VStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundColor(.orange)
                        Text("无法读取").foregroundColor(.secondary)
                    }
                } else if lines.isEmpty && !truncated {
                    ProgressView()
                } else {
                    VStack(spacing: 0) {
                        HStack {
                            Text("\(lang.rawValue.uppercased()) · \(lineCount) 行\(truncated ? "（仅前 \(maxLines) 行）" : "") · 简化高亮")
                                .font(.caption2).foregroundColor(.secondary)
                            Spacer()
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color(UIColor.tertiarySystemBackground))
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(Array(lines.enumerated()), id: \.offset) { idx, line in
                                    HStack(alignment: .top, spacing: 8) {
                                        Text("\(idx + 1)")
                                            .foregroundColor(.secondary.opacity(0.5))
                                            .frame(width: 42, alignment: .trailing)
                                        line
                                    }
                                    .font(.system(size: 12, design: .monospaced))
                                    .padding(.vertical, 1)
                                }
                            }
                            .padding(8)
                        }
                        HStack {
                            Spacer()
                            Button {
                                showEditor = true
                            } label: {
                                Label("编辑", systemImage: "pencil")
                            }
                        }
                        .padding(.horizontal)
                        .padding(.vertical, 6)
                        .background(Color(UIColor.tertiarySystemBackground))
                    }
                }
            }
            .navigationTitle(item.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { presentationMode.wrappedValue.dismiss() }
                }
            }
            .sheet(isPresented: $showEditor) {
                NavigationView {
                    TextEditorScreen(url: item.url)
                }
                .navigationViewStyle(.stack)
            }
            .onAppear { load() }
        }
        .navigationViewStyle(.stack)
    }

    private func load() {
        let url = item.url
        let langV = SyntaxHighlighter.lang(for: url.pathExtension)
        let limit = maxBytes
        let lineLimit = maxLines
        Task.detached(priority: .userInitiated) {
            guard let data = try? Data(contentsOf: url, options: [.alwaysMapped]), !data.isEmpty else {
                await MainActor.run { failed = true }
                return
            }
            var bytes = data
            var tr = false
            if bytes.count > limit {
                bytes = bytes.prefix(limit)
                tr = true
            }
            let text = String(decoding: bytes, as: UTF8.self)
            var arr = text.components(separatedBy: .newlines)
            if arr.count > lineLimit {
                arr = Array(arr.prefix(lineLimit))
                tr = true
            }
            let rendered = arr.map { SyntaxHighlighter.attributedLine($0, lang: langV) }
            await MainActor.run {
                lines = rendered
                lang = langV
                lineCount = arr.count
                truncated = tr
            }
        }
    }
}
