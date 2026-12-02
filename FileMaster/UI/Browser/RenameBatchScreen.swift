import SwiftUI
import Foundation

/// 正则批量重命名（对应 MT 的批量重命名）
struct RenameBatchScreen: View {
    let files: [URL]
    let onDone: () -> Void
    @Environment(\.presentationMode) private var presentationMode

    @State private var pattern = ""
    @State private var template = "$0"
    @State private var preview: [(String, String?, String?)] = []  // (原名, 新名, 错误)
    @State private var applying = false
    @State private var message = ""
    @State private var showError = false

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("正则替换"),
                        footer: Text("查找模式为正则；替换模板中 $0 表示整个匹配，$1/$2 表示第 1/2 个捕获组。仅重命名文件名，不影响扩展名以外路径。")) {
                    TextField("查找（正则），如 IMG-(\\d+)", text: $pattern)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                        .font(.system(.footnote, design: .monospaced))
                        .onChange(of: pattern) { _ in buildPreview() }
                    TextField("替换模板，如 IMG_$1", text: $template)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                        .font(.system(.footnote, design: .monospaced))
                        .onChange(of: template) { _ in buildPreview() }
                }

                Section(header: Text("预览（\(preview.count) 项）")) {
                    if preview.isEmpty {
                        Text("输入正则后生成预览").foregroundColor(.secondary).font(.footnote)
                    }
                    ForEach(Array(preview.enumerated()), id: \.offset) { _, row in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.0).font(.footnote).foregroundColor(.secondary).lineLimit(1)
                            if let err = row.2 {
                                Label(err, systemImage: "xmark.octagon").font(.caption).foregroundColor(.red)
                            } else if let new = row.1 {
                                HStack(spacing: 4) {
                                    Image(systemName: "arrow.right").font(.caption2).foregroundColor(.green)
                                    Text(new).font(.footnote).foregroundColor(.primary).lineLimit(1)
                                }
                            }
                        }
                    }
                }

                Section {
                    Button {
                        apply()
                    } label: {
                        if applying {
                            HStack { ProgressView(); Text("执行中…") }
                        } else {
                            Label("执行重命名", systemImage: "checkmark.circle")
                        }
                    }
                    .disabled(applying || preview.isEmpty || preview.contains { $0.2 != nil } || !preview.contains { $0.1 != nil && $0.1 != $0.0 })
                }
            }
            .navigationTitle("批量重命名")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { presentationMode.wrappedValue.dismiss() }
                }
            }
            .alert("提示", isPresented: $showError) {
                Button("好", role: .cancel) {}
            } message: {
                Text(message)
            }
            .onAppear { buildPreview() }
        }
        .navigationViewStyle(.stack)
    }

    private func buildPreview() {
        guard let re = try? NSRegularExpression(pattern: pattern) else {
            preview = files.map { ($0.lastPathComponent, nil, "正则无效") }
            return
        }
        var result: [(String, String?, String?)] = []
        for url in files {
            let name = url.lastPathComponent
            let range = NSRange(location: 0, length: name.utf16.count)
            let newName = re.stringByReplacingMatches(in: name, range: range, withTemplate: template)
            if newName.isEmpty {
                result.append((name, nil, "结果为空，跳过"))
            } else if newName == name {
                result.append((name, name, nil))
            } else {
                result.append((name, newName, nil))
            }
        }
        preview = result
    }

    private func apply() {
        applying = true
        let jobs: [(URL, String)] = preview.compactMap { row in
            guard let newName = row.1, newName != row.0 else { return nil }
            guard let url = files.first(where: { $0.lastPathComponent == row.0 }) else { return nil }
            return (url, newName)
        }
        Task.detached(priority: .userInitiated) {
            var ok = 0
            var errs: [String] = []
            for (url, newName) in jobs {
                do {
                    try FileOperations.rename(url, to: newName)
                    ok += 1
                } catch {
                    errs.append("\(url.lastPathComponent): \(error.localizedDescription)")
                }
            }
            await MainActor.run {
                applying = false
                onDone()
                if errs.isEmpty {
                    message = "已重命名 \(ok) 项"
                } else {
                    message = "成功 \(ok) 项；失败：\n" + errs.prefix(3).joined(separator: "\n")
                }
                showError = true
                if errs.isEmpty {
                    presentationMode.wrappedValue.dismiss()
                }
            }
        }
    }
}
