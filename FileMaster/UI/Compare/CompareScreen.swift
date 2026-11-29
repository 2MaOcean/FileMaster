import SwiftUI

/// 文件比较（文本行 diff / 二进制首个差异）
struct CompareScreen: View {
    let first: FileItem
    @Environment(\.presentationMode) private var presentationMode

    @State private var secondPath = ""
    @State private var result: DiffService.Result?
    @State private var comparing = false
    @State private var errorText = ""

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("文件 A")) {
                    Text(first.path).font(.system(.footnote, design: .monospaced))
                }
                Section(header: Text("文件 B")) {
                    TextField("/path/to/other/file", text: $secondPath)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                        .font(.system(.footnote, design: .monospaced))
                    Button("比较") { compare() }
                        .disabled(secondPath.isEmpty || comparing)
                }
                if let result {
                    Section(header: Text("结果")) {
                        Label(result.identical ? "完全相同" : "内容不同",
                              systemImage: result.identical ? "checkmark.circle" : "exclamationmark.triangle")
                            .foregroundColor(result.identical ? .green : .orange)
                        Text(result.summary).font(.footnote).foregroundColor(.secondary)
                    }
                    if let diffs = result.lineDiffs {
                        Section(header: Text("行差异")) {
                            ScrollView {
                                LazyVStack(alignment: .leading, spacing: 2) {
                                    ForEach(diffs) { d in
                                        diffRow(d)
                                    }
                                }
                                .font(.system(size: 11, design: .monospaced))
                                .padding(.vertical, 4)
                            }
                            .frame(height: 320)
                        }
                    }
                }
                if !errorText.isEmpty {
                    Section { Text(errorText).foregroundColor(.red).font(.footnote) }
                }
            }
            .navigationTitle("文件比较")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { presentationMode.wrappedValue.dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    @ViewBuilder
    private func diffRow(_ d: DiffService.LineDiff) -> some View {
        let color: Color = {
            switch d.kind {
            case .same: return .secondary
            case .add: return .green
            case .remove: return .red
            case .change: return .orange
            }
        }()
        HStack(alignment: .top, spacing: 6) {
            Text(prefix(d)).foregroundColor(color).frame(width: 24, alignment: .center)
            VStack(alignment: .leading, spacing: 1) {
                if let l = d.leftText {
                    HStack(spacing: 4) {
                        Text(d.leftNo.map { "\($0)" } ?? "").foregroundColor(.secondary).frame(width: 34, alignment: .trailing)
                        Text(l.isEmpty ? " " : l).foregroundColor(d.kind == .remove || d.kind == .change ? .red : .primary)
                    }
                }
                if let r = d.rightText {
                    HStack(spacing: 4) {
                        Text(d.rightNo.map { "\($0)" } ?? "").foregroundColor(.secondary).frame(width: 34, alignment: .trailing)
                        Text(r.isEmpty ? " " : r).foregroundColor(d.kind == .add || d.kind == .change ? .green : .primary)
                    }
                }
            }
        }
    }

    private func prefix(_ d: DiffService.LineDiff) -> String {
        switch d.kind {
        case .same: return " "
        case .add: return "+"
        case .remove: return "−"
        case .change: return "≠"
        }
    }

    private func compare() {
        let secondURL = URL(fileURLWithPath: secondPath.trimmingCharacters(in: .whitespaces))
        guard FileManager.default.fileExists(atPath: secondURL.path) else {
            errorText = "文件 B 不存在：\(secondPath)"
            return
        }
        errorText = ""
        comparing = true
        let a = first.url
        Task.detached(priority: .userInitiated) {
            let r = DiffService.compare(aURL: a, bURL: secondURL)
            await MainActor.run {
                comparing = false
                if let r {
                    result = r
                } else {
                    errorText = "比较失败（文件不可读）"
                }
            }
        }
    }
}
