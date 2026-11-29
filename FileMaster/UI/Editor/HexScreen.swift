import SwiftUI

/// 十六进制编辑器（可编辑：改字节 / 查找 / 跳转，保存写回）
struct HexScreen: View {
    let item: FileItem
    @Environment(\.presentationMode) private var presentationMode

    @State private var data: Data?
    @State private var original: Data?
    @State private var truncated = false
    @State private var totalFileSize: Int64 = 0
    @State private var isDirty = false
    @State private var saving = false

    @State private var jumpText = ""
    @State private var searchText = ""
    @State private var lastFound: Int?

    @State private var showEdit = false
    @State private var editOffsetText = ""
    @State private var editValueText = ""
    @State private var message = ""
    @State private var showError = false

    private let maxBytes = 16 * 1024 * 1024

    var body: some View {
        NavigationView {
            Group {
                if let data {
                    VStack(spacing: 0) {
                        if truncated || isDirty {
                            HStack {
                                if truncated {
                                    Text("仅前 \(ByteCountFormatter.string(fromByteCount: Int64(maxBytes), countStyle: .file))（共 \(ByteCountFormatter.string(fromByteCount: totalFileSize, countStyle: .file))）")
                                        .font(.caption).foregroundColor(.orange)
                                }
                                if isDirty {
                                    Text("● 已修改（未保存）").font(.caption).foregroundColor(.red)
                                }
                                Spacer()
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                        }
                        tools
                        ScrollViewReader { proxy in
                            ScrollView {
                                LazyVStack(alignment: .leading, spacing: 1) {
                                    let totalLines = (data.count + 15) / 16
                                    ForEach(0..<totalLines, id: \.self) { line in
                                        hexRow(line, in: data)
                                            .id(line)
                                    }
                                }
                                .padding()
                                .font(.system(size: 11, design: .monospaced))
                            }
                            .onChange(of: lastFound) { target in
                                if let target {
                                    proxy.scrollTo(target / 16, anchor: .middle)
                                }
                            }
                        }
                    }
                    .onTapGesture { }
                } else {
                    ProgressView()
                }
            }
            .navigationTitle(item.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { confirmCloseIfDirty() }
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    if saving { ProgressView() }
                    if isDirty {
                        Button("保存") { save() }.disabled(saving)
                        Button("还原") { revert() }
                    }
                    Button("改字节") { showEdit = true }
                        .disabled(data == nil)
                }
            }
            .sheet(isPresented: $showEdit) { editSheet }
            .alert("提示", isPresented: $showError) {
                Button("好", role: .cancel) {}
            } message: {
                Text(message)
            }
            .onAppear { load() }
        }
        .navigationViewStyle(.stack)
    }

    private var tools: some View {
        HStack(spacing: 8) {
            TextField("跳转偏移(hex)", text: $jumpText)
                .keyboardType(.asciiCapable)
                .autocapitalization(.none)
                .font(.system(size: 12, design: .monospaced))
                .textFieldStyle(.roundedBorder)
                .frame(width: 120)
                .onSubmit { jump() }
            Button("跳转") { jump() }
            TextField("查找(hex/文本)", text: $searchText)
                .keyboardType(.asciiCapable)
                .autocapitalization(.none)
                .font(.system(size: 12, design: .monospaced))
                .textFieldStyle(.roundedBorder)
                .onSubmit { findNext() }
            Button("查找") { findNext() }
            Spacer()
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color(UIColor.tertiarySystemBackground))
    }

    private var editSheet: some View {
        NavigationView {
            Form {
                Section(header: Text("修改字节（偏移为十六进制，值为两位十六进制）")) {
                    TextField("偏移，如 1A2B", text: $editOffsetText)
                        .keyboardType(.asciiCapable)
                        .autocapitalization(.none)
                        .font(.system(.body, design: .monospaced))
                    TextField("新值，如 FF", text: $editValueText)
                        .keyboardType(.asciiCapable)
                        .autocapitalization(.none)
                        .font(.system(.body, design: .monospaced))
                    Button("应用（继续编辑其它字节）") { applyEdit() }
                }
                Section {
                    Button("关闭弹窗", role: .cancel) { showEdit = false }
                }
            }
            .navigationTitle("修改字节")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showEdit = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("应用") { applyEdit() }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    // MARK: - 行渲染

    private func hexRow(_ line: Int, in data: Data) -> some View {
        let start = line * 16
        let end = min(start + 16, data.count)
        let slice = data[start..<end]
        let offsetHex = String(format: "%08X", start)
        let hex = slice.map { String(format: "%02X", $0) }.joined(separator: " ")
        let ascii = slice.map { ($0 >= 0x20 && $0 < 0x7F) ? String(UnicodeScalar($0)) : "." }.joined()
        let isHit = lastFound.map { $0 >= start && $0 < end } ?? false
        return HStack(spacing: 8) {
            Text(offsetHex)
                .foregroundColor(isHit ? .yellow : .secondary)
            Text(hex)
                .foregroundColor(isHit ? .yellow : .primary)
            Spacer(minLength: 8)
            Text(ascii)
                .foregroundColor(isHit ? .yellow : .blue.opacity(0.75))
        }
        .lineLimit(1)
    }

    // MARK: - 数据

    private func load() {
        let attrs = try? FileManager.default.attributesOfItem(atPath: item.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        totalFileSize = size
        let url = item.url
        let limit = Int64(maxBytes)
        Task.detached(priority: .userInitiated) {
            let d: Data
            var tr = false
            if size > limit {
                d = try Data(contentsOf: url).prefix(Int(maxBytes))
                tr = true
            } else {
                d = (try? Data(contentsOf: url)) ?? Data()
            }
            await MainActor.run {
                data = d
                original = d
                truncated = tr
            }
        }
    }

    private func jump() {
        guard data != nil else { return }
        let hex = jumpText.trimmingCharacters(in: .whitespaces).lowercased()
            .replacingOccurrences(of: "0x", with: "")
        guard let off = Int(hex, radix: 16), off < (data?.count ?? 0) else {
            message = "偏移无效或超出范围"
            showError = true
            return
        }
        lastFound = off
    }

    private func findNext() {
        guard let data else { return }
        let q = searchText.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        let pattern: Data
        if q.range(of: "^[0-9a-fA-F]+$", options: .regularExpression) != nil, q.count % 2 == 0 {
            var bytes: [UInt8] = []
            var i = q.startIndex
            while i < q.endIndex {
                let next = q.index(i, offsetBy: 2)
                bytes.append(UInt8(q[i..<next], radix: 16) ?? 0)
                i = next
            }
            pattern = Data(bytes)
        } else {
            pattern = Data(q.utf8)
        }
        guard !pattern.isEmpty else {
            message = "搜索内容为空"
            showError = true
            return
        }
        let start = (lastFound ?? -1) + 1
        var range: Range<Data.Index>?
        if start < data.count {
            range = data.range(of: pattern, options: [], in: start..<data.count)
        }
        if range == nil, start > 0 {
            range = data.range(of: pattern, options: [], in: 0..<data.count) // 循环回绕
        }
        if let r = range {
            lastFound = r.lowerBound
        } else {
            message = "未找到：\(q)"
            showError = true
        }
    }

    private func applyEdit() {
        guard var d = data else { return }
        let offText = editOffsetText.trimmingCharacters(in: .whitespaces)
            .lowercased().replacingOccurrences(of: "0x", with: "")
        let valText = editValueText.trimmingCharacters(in: .whitespaces)
        guard let off = Int(offText, radix: 16), off < d.count else {
            message = "偏移无效"
            showError = true
            return
        }
        guard let val = UInt8(valText, radix: 16) else {
            message = "新值无效（应为两位十六进制，如 FF）"
            showError = true
            return
        }
        d[d.startIndex + off] = val
        data = d
        isDirty = true
        lastFound = off
        editOffsetText = ""
        editValueText = ""
    }

    private func save() {
        guard let d = data, isDirty else { return }
        saving = true
        let url = item.url
        Task.detached(priority: .userInitiated) {
            do {
                try d.write(to: url, options: .atomic)
                await MainActor.run {
                    original = d
                    isDirty = false
                    saving = false
                    message = "已保存"
                    showError = true
                }
            } catch {
                await MainActor.run {
                    saving = false
                    message = "保存失败：\(error.localizedDescription)"
                    showError = true
                }
            }
        }
    }

    private func revert() {
        guard let o = original else { return }
        data = o
        isDirty = false
    }

    private func confirmCloseIfDirty() {
        if isDirty {
            message = "有未保存的修改，先保存或还原再关闭"
            showError = true
        } else {
            presentationMode.wrappedValue.dismiss()
        }
    }
}
