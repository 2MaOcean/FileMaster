import SwiftUI

/// 只读十六进制查看器。
/// 超过 16 MB 的文件只加载前 16 MB 并提示。
struct HexScreen: View {
    let item: FileItem
    @Environment(\.presentationMode) private var presentationMode

    @State private var data: Data?
    @State private var truncated = false
    @State private var totalFileSize: Int64 = 0

    private let maxBytes = 16 * 1024 * 1024

    var body: some View {
        NavigationView {
            Group {
                if let data {
                    VStack(spacing: 0) {
                        if truncated {
                            Text("仅显示前 \(ByteCountFormatter.string(fromByteCount: Int64(maxBytes), countStyle: .file))（共 \(ByteCountFormatter.string(fromByteCount: totalFileSize, countStyle: .file))）")
                                .font(.caption)
                                .foregroundColor(.orange)
                                .padding(.vertical, 4)
                        }
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 1) {
                                let totalLines = (data.count + 15) / 16
                                ForEach(0..<totalLines, id: \.self) { line in
                                    hexRow(line, in: data)
                                }
                            }
                            .padding()
                            .font(.system(size: 11, design: .monospaced))
                        }
                    }
                } else {
                    ProgressView()
                }
            }
            .navigationTitle(item.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { presentationMode.wrappedValue.dismiss() }
                }
            }
            .onAppear { load() }
        }
        .navigationViewStyle(.stack)
    }

    private func load() {
        let attrs = try? FileManager.default.attributesOfItem(atPath: item.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        totalFileSize = size
        let url = item.url
        let limit = Int64(maxBytes)
        Task.detached(priority: .userInitiated) {
            if size > limit {
                let d = try Data(contentsOf: url).prefix(Int(maxBytes))
                await MainActor.run {
                    data = d
                    truncated = true
                }
            } else {
                let d = (try? Data(contentsOf: url)) ?? Data()
                await MainActor.run {
                    data = d
                    truncated = false
                }
            }
        }
    }

    private func hexRow(_ line: Int, in data: Data) -> some View {
        let start = line * 16
        let end = min(start + 16, data.count)
        let slice = data[start..<end]
        let offsetHex = String(format: "%08X", start)
        let hex = slice.map { String(format: "%02X", $0) }.joined(separator: " ")
        let ascii = slice.map { ($0 >= 0x20 && $0 < 0x7F) ? String(UnicodeScalar($0)) : "." }.joined()
        return HStack(spacing: 8) {
            Text(offsetHex)
                .foregroundColor(.secondary)
            Text(hex)
            Spacer(minLength: 8)
            Text(ascii)
                .foregroundColor(.blue.opacity(0.75))
        }
        .lineLimit(1)
    }
}
