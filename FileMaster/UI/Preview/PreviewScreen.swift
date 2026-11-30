import SwiftUI
import AVKit
import PDFKit
import ImageIO

/// 媒体预览：图片 / 音视频 / PDF。
struct PreviewScreen: View {
    let item: FileItem
    var showClose: Bool = true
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
                    if showClose {
                        Button("关闭") { presentationMode.wrappedValue.dismiss() }
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}

struct ImageView: View {
    let url: URL
    @State private var image: UIImage?
    @State private var exif: [(String, String)] = []

    var body: some View {
        VStack(spacing: 0) {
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
            if !exif.isEmpty {
                List(exif, id: \.0) { kv in
                    HStack {
                        Text(kv.0).foregroundColor(.secondary)
                        Spacer()
                        Text(kv.1).font(.footnote).lineLimit(2).multilineTextAlignment(.trailing)
                    }
                }
                .frame(height: 220)
                .listStyle(.plain)
            }
        }
        .onAppear {
            Task.detached(priority: .userInitiated) {
                let img = UIImage(contentsOfFile: url.path)
                let rows = readExif()
                await MainActor.run {
                    self.image = img
                    self.exif = rows
                }
            }
        }
    }

    private func readExif() -> [(String, String)] {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any] else {
            return []
        }
        var rows: [(String, String)] = []
        if let w = props["PixelWidth"] as? Int, let h = props["PixelHeight"] as? Int {
            rows.append(("尺寸", "\(w) × \(h)"))
        }
        if let o = props["Orientation"] {
            rows.append(("方向", "\(o)"))
        }
        let exif = props["{Exif}"] as? [String: Any]
        let tiff = props["{TIFF}"] as? [String: Any]
        if let dt = exif?["DateTimeOriginal"] as? String { rows.append(("拍摄时间", dt)) }
        if let mk = tiff?["Make"] as? String { rows.append(("厂商", mk)) }
        if let md = tiff?["Model"] as? String { rows.append(("型号", md)) }
        if let f = exif?["FNumber"] as? NSNumber { rows.append(("光圈", "f/\(f)")) }
        if let e = exif?["ExposureTime"] as? NSNumber, e.doubleValue > 0 {
            rows.append(("快门", "1/\(Int((1.0 / e.doubleValue).rounded()))s"))
        }
        if let iso = (exif?["ISOSpeedRatings"] as? [NSNumber])?.first {
            rows.append(("ISO", "\(iso)"))
        }
        if let soft = tiff?["Software"] as? String { rows.append(("软件", soft)) }
        return rows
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
