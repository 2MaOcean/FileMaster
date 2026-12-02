import SwiftUI
import CoreText
import UIKit

/// 字体预览（对应 MT 的字体查看）
/// iOS 的 UIFont/UIFontDescriptor 与 CTFont 无桥接 API：
/// 进程内注册字体（CTFontManagerRegisterFontsForURL，.process 作用域）
/// 后用 Font.custom(psName, size:) 渲染，滑杆大小实时生效。
struct FontPreviewScreen: View {
    let item: FileItem
    @Environment(\.presentationMode) private var presentationMode
    @State private var size: CGFloat = 22
    @State private var fontName: String?

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                if let fontName {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            previewBlock("标题样张", "FileMaster 字体预览", fontName)
                            previewBlock("英文", "The quick brown fox jumps over the lazy dog 0123456789", fontName)
                            previewBlock("中文", "永和九年，岁在癸丑。苟利国家生死以，岂因祸福避趋之。", fontName)
                            previewBlock("符号", "ABC abc ①②③ @#$% … —— 「」『』", fontName)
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

    private func previewBlock(_ label: String, _ text: String, _ name: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundColor(.secondary)
            Text(text)
                .font(Font.custom(name, size: size))
                .foregroundColor(.primary)
        }
    }

    private func load() {
        let url = item.url
        Task.detached(priority: .userInitiated) {
            var name: String?
            var cfError: Unmanaged<CFError>?
            // .process 作用域：仅本进程可见，App 退出自动失效
            // 注：CTFontCreateWithURL / CTFontManagerCreateFontDescriptorFromURL 均未导入 Swift，
            //     PostScript 名直接从 CGFont 取。
            if CTFontManagerRegisterFontsForURL(url as CFURL, .process, &cfError),
               let data = try? Data(contentsOf: url),
               let provider = CGDataProvider(data: data as CFData),
               let cg = CGFont(provider) {
                name = cg.postScriptName as String?
            }
            await MainActor.run { self.fontName = name }
        }
    }
}
