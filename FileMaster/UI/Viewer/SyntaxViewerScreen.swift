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

    /// 行级高亮：字符串、注释、关键字、数字
    static func attributedLine(_ line: String, lang: Lang) -> AttributedString {
        var s = AttributedString(line.isEmpty ? " " : line)
        s.foregroundColor = UIColor.secondaryLabel
        guard lang != .none else { return s }

        let kw = keywords(lang)
        let chars = Array(line)
        var i = 0
        var ranges: [(Range<Int>, Color)] = []

        func commentStart() -> Int? {
            switch lang {
            case .swift, .js, .clike: return line.range(of: "//")?.lowercasedOffset
            case .python, .shell: return line.range(of: "#")?.lowercasedOffset
            default: return nil
            }
        }

        if let cs = commentStart(), cs >= 0 {
            ranges.append((cs..<chars.count, UIColor.systemGreen))
            apply(ranges, to: &s)
            return s
        }

        var start: Int? = nil
        while i < chars.count {
            let c = chars[i]
            if c == "\"" || c == "'" {
                var j = i + 1
                while j < chars.count, chars[j] != c {
                    if chars[j] == "\\" { j += 1 }
                    j += 1
                }
                ranges.append((i..<min(j + 1, chars.count), UIColor.systemRed))
                i = j + 1
                start = nil
                continue
            }
            if c.isNumber, start == nil {
                var j = i
                while j < chars.count, chars[j].isNumber || chars[j] == "." { j += 1 }
                ranges.append((i..<j, UIColor.systemOrange))
                i = j
                continue
            }
            if c.isLetter || c == "_" {
                if start == nil { start = i }
            } else {
                if let st = start {
                    let word = String(chars[st..<i])
                    if kw.contains(word) { ranges.append((st..<i, UIColor.systemIndigo)) }
                    start = nil
                }
            }
            i += 1
        }
        if let st = start, st < chars.count {
            let word = String(chars[st...])
            if kw.contains(word) { ranges.append((st..<chars.count, UIColor.systemIndigo)) }
        }
        apply(ranges, to: &s)
        return s
    }

    private static func apply(_ ranges: [(Range<Int>, Color)], to s: inout AttributedString) {
        for (r, color) in ranges {
            guard let lower = s.index(s.startIndex, offsetBy: r.lowerBound, limitedBy: s.endIndex),
                  let upper = s.index(s.startIndex, offsetBy: min(r.upperBound, charsCount(s)), limitedBy: s.endIndex),
                  lower <= upper else { continue }
            s[lower..<upper].foregroundColor = color
        }
    }

    private static func charsCount(_ s: AttributedString) -> Int {
        s.characters.count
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
