import SwiftUI

struct EditorTarget: Identifiable {
    let id = UUID()
    let url: URL
}

/// 文本 / plist 编辑器。
/// 二进制 plist 自动转为 XML 展示，保存时保持合法 plist。
struct TextEditorScreen: View {
    let url: URL
    var showClose: Bool = true
    @Environment(\.presentationMode) private var presentationMode

    @State private var text = ""
    @State private var originalText = ""
    @State private var loaded = false
    @State private var saving = false
    @State private var isBinaryPlist = false
    @State private var tooLarge = false
    @State private var notWritable = false
    @State private var errorText = ""
    @State private var showError = false
    @State private var showFind = false
    @State private var findText = ""
    @State private var replaceText = ""

    private let maxTextSize = 32 * 1024 * 1024

    var body: some View {
        NavigationView {
            Group {
                if tooLarge {
                    VStack(spacing: 12) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.largeTitle)
                            .foregroundColor(.orange)
                        Text("文件超过 32 MB，不适合文本编辑（可尝试 Hex 或命令行处理）")
                            .foregroundColor(.secondary)
                    }
                } else if loaded {
                    VStack(spacing: 0) {
                        TextEditor(text: $text)
                            .font(.system(size: 13, design: .monospaced))
                            .autocapitalization(.none)
                            .disableAutocorrection(true)
                            .disabled(notWritable)
                        if showFind {
                            findBar
                        }
                    }
                } else {
                    ProgressView()
                }
            }
            .padding(.top, 4)
            .navigationTitle(url.lastPathComponent)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if showClose {
                        Button("关闭") { presentationMode.wrappedValue.dismiss() }
                    }
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    if saving { ProgressView() }
                    Button {
                        showFind.toggle()
                    } label: {
                        Image(systemName: "magnifyingglass")
                    }
                    .disabled(!loaded)
                    Button("保存") { save() }
                        .disabled(!loaded || tooLarge || saving || text == originalText || notWritable)
                }
            }
            .alert("保存失败", isPresented: $showError) {
                Button("好", role: .cancel) {}
            } message: {
                Text(errorText)
            }
            .onAppear { load() }
        }
        .navigationViewStyle(.stack)
    }

    private var matchCount: Int {
        guard !findText.isEmpty else { return 0 }
        return text.components(separatedBy: findText).count - 1
    }

    private var findBar: some View {
        HStack(spacing: 8) {
            TextField("查找", text: $findText)
                .autocapitalization(.none)
                .disableAutocorrection(true)
                .font(.system(size: 13, design: .monospaced))
                .textFieldStyle(.roundedBorder)
            Text("\(matchCount)")
                .font(.caption)
                .foregroundColor(matchCount > 0 ? .green : .secondary)
                .frame(width: 30)
            TextField("替换为", text: $replaceText)
                .autocapitalization(.none)
                .disableAutocorrection(true)
                .font(.system(size: 13, design: .monospaced))
                .textFieldStyle(.roundedBorder)
            Button("全部替换", action: replaceAll)
                .font(.caption)
                .disabled(findText.isEmpty || notWritable)
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color(UIColor.tertiarySystemBackground))
    }

    private func replaceAll() {
        guard !findText.isEmpty else { return }
        text = text.replacingOccurrences(of: findText, with: replaceText)
    }

    private func load() {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        notWritable = !FileManager.default.isWritableFile(atPath: url.path)
        if size > Int64(maxTextSize) {
            tooLarge = true
            loaded = true
            return
        }
        Task.detached(priority: .userInitiated) {
            var binPlist = false
            var t = ""
            do {
                let data = try Data(contentsOf: url)
                // bplist00 魔数 → 转 XML 展示
                if data.starts(with: [0x62, 0x70, 0x6C, 0x69, 0x73, 0x74]) {
                    binPlist = true
                    let obj = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
                    t = String(data: try PropertyListSerialization.data(fromPropertyList: obj, format: .xml, options: 0), encoding: .utf8) ?? ""
                } else {
                    t = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
                }
            } catch {
                await MainActor.run {
                    errorText = error.localizedDescription
                    showError = true
                }
            }
            await MainActor.run {
                isBinaryPlist = binPlist
                text = t
                originalText = t
                loaded = true
            }
        }
    }

    private func save() {
        saving = true
        let t = text
        let bin = isBinaryPlist
        let path = url.path
        Task.detached(priority: .userInitiated) {
            do {
                let data: Data
                if bin {
                    let obj = try PropertyListSerialization.propertyList(
                        from: Data(t.utf8), options: [.mutableContainersAndLeaves], format: nil)
                    data = try PropertyListSerialization.data(fromPropertyList: obj, format: .xml, options: 0)
                } else {
                    data = Data(t.utf8)
                }
                try data.write(to: url, options: .atomic)
                await MainActor.run {
                    originalText = t
                    saving = false
                }
            } catch {
                await MainActor.run {
                    errorText = error.localizedDescription
                    showError = true
                    saving = false
                }
            }
        }
    }
}
