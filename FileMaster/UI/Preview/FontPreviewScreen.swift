import SwiftUI
import CoreText
import UIKit

/// 字体预览（对应 MT 的字体查看）
struct FontPreviewScreen: View {
    let item: FileItem
    @Environment(\.presentationMode) private var presentationMode
    @State private var size: CGFloat = 22
    @State private var font: UIFont?

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                if let font {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            previewBlock("标题样张", "FileMaster 字体预览", font)
                            previewBlock("英文", "The quick brown fox jumps over the lazy dog 0123456789", font)
                            previewBlock("中文", "永和九年，岁在癸丑。苟利国家生死以，岂因祸福避趋之。", font)
                            previewBlock("符号", "ABC abc ①②③ @#$% … —— 「」『』", font)
                        }
                        .padding()
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    HStack {
                        Text("大小 \(Int(size))")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Slider(value: $size, in: 10...64)
                    }
                    .padding(.horizontal)
                    .padding(.bottom, 10)
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "textformat").font(.largeTitle).foregroundColor(.secondary)
                        Text("无法加载该字体").foregroundColor(.secondary)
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
            .onAppear { load() }
        }
        .navigationViewStyle(.stack)
    }

    private func previewBlock(_ label: String, _ text: String, _ font: UIFont) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundColor(.secondary)
            Text(text)
                .font(Font(font))
                .foregroundColor(.primary)
        }
    }

    private func load() {
        let url = item.url
        Task.detached(priority: .userInitiated) {
            var f: UIFont?
            if let data = try? Data(contentsOf: url),
               let provider = CGDataProvider(data: data as CFData),
               let cg = CGFont(provider) {
                // iOS 的 UIFont 与 CTFont 不桥接，走 descriptor 转换
                let ct = CTFontCreateWithGraphicsFont(cg, 22, nil, nil)
                f = UIFont(descriptor: UIFontDescriptor(fontDescriptor: CTFontCopyFontDescriptor(ct)), size: 22)
            }
            await MainActor.run { self.font = f }
        }
    }
}
