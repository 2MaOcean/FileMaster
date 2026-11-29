import SwiftUI
import AVKit
import PDFKit

/// 媒体预览：图片 / 音视频 / PDF。
struct PreviewScreen: View {
    let item: FileItem
    @Environment(\.presentationMode) private var presentationMode

    var body: some View {
        NavigationView {
            Group {
                switch FileKind.mediaKind(of: item.url) {
                case .image:
                    ImageView(url: item.url)
                case .video, .audio:
                    PlayerView(url: item.url, isAudio: FileKind.mediaKind(of: item.url) == .audio)
                case .pdf:
                    PDFKitView(url: item.url)
                case .other:
                    Text("无法预览此类型").foregroundColor(.secondary)
                }
            }
            .navigationTitle(item.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { presentationMode.wrappedValue.dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}

struct ImageView: View {
    let url: URL
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                ScrollView([.horizontal, .vertical]) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity)
                }
            } else {
                ProgressView()
            }
        }
        .onAppear {
            Task.detached(priority: .userInitiated) {
                let img = UIImage(contentsOfFile: url.path)
                await MainActor.run { self.image = img }
            }
        }
    }
}

struct PlayerView: View {
    let url: URL
    let isAudio: Bool
    @State private var player: AVPlayer?

    var body: some View {
        VStack(spacing: 20) {
            if let player {
                VideoPlayer(player: player)
                    .frame(height: isAudio ? 220 : 400)
                    .onAppear { player.play() }
                    .onDisappear { player.pause() }
            } else {
                ProgressView()
            }
        }
        .padding()
        .onAppear {
            let p = AVPlayer(url: url)
            self.player = p
        }
    }
}

struct PDFKitView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.document = PDFDocument(url: url)
        return view
    }

    func updateUIView(_ uiView: PDFView, context: Context) {}
}
