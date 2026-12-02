import SwiftUI

/// 鲜亮扁平主题（无液态玻璃；深浅色自适应）
enum Theme {
    private static func dynamic(light: UIColor, dark: UIColor) -> Color {
        Color(UIColor { trait in
            trait.userInterfaceStyle == .dark ? dark : light
        })
    }

    static let accent = Color(red: 0.29, green: 0.35, blue: 0.96)      // 亮靛蓝
    static let accentSoft = dynamic(
        light: UIColor(red: 0.88, green: 0.90, blue: 1.00, alpha: 1),
        dark: UIColor(red: 0.18, green: 0.20, blue: 0.34, alpha: 1))
    static let cardBg = dynamic(light: .white, dark: UIColor(white: 0.11, alpha: 1))
    static let pageBg = dynamic(
        light: UIColor(red: 0.96, green: 0.97, blue: 0.99, alpha: 1),
        dark: UIColor(white: 0.07, alpha: 1))

    static let folder = Color(red: 0.16, green: 0.52, blue: 1.00)
    static let image = Color(red: 0.10, green: 0.76, blue: 0.45)
    static let audio = Color(red: 0.62, green: 0.34, blue: 0.95)
    static let video = Color(red: 0.95, green: 0.32, blue: 0.55)
    static let pdf = Color(red: 0.93, green: 0.28, blue: 0.28)
    static let archive = Color(red: 0.98, green: 0.58, blue: 0.12)
    static let code = Color(red: 0.00, green: 0.62, blue: 0.62)
    static let data = Color(red: 0.30, green: 0.72, blue: 0.72)
    static let binary = Color(red: 0.55, green: 0.42, blue: 0.30)
    static let doc = Color(red: 0.45, green: 0.52, blue: 0.60)

    /// 图标底块配色（鲜亮色块 + 白色图标）
    static func tile(for item: FileItem) -> (bg: Color, icon: String) {
        if item.isDirectory {
            return (folder, "folder.fill")
        }
        switch item.url.pathExtension.lowercased() {
        case "png", "jpg", "jpeg", "gif", "webp", "heic", "bmp", "tiff":
            return (image, "photo.fill")
        case "mp3", "m4a", "aac", "wav", "flac":
            return (audio, "music.note")
        case "mp4", "mov", "m4v":
            return (video, "video.fill")
        case "pdf":
            return (pdf, "doc.richtext.fill")
        case "zip", "tar", "gz", "tgz", "bz2", "xz", "7z", "ipa":
            return (archive, "doc.zipper")
        case "swift", "m", "h", "c", "cpp", "py", "js", "ts", "java", "kt", "rs", "go", "sh", "lua":
            return (code, "chevron.left.forwardslash.chevron.right")
        case "json", "xml", "yml", "yaml", "csv", "html", "css", "plist", "mobileconfig":
            return (data, "curlybraces")
        case "ipa", "deb", "dylib", "a", "o", "so", "dll", "ttf", "otf":
            return (binary, "shippingbox.fill")
        case "txt", "log", "md", "":
            return (doc, "doc.plaintext.fill")
        default:
            return (doc, "doc.fill")
        }
    }
}

/// 鲜亮文件行（彩色圆角图标底块 + 白图标，列表卡片风）
struct FileTileIcon: View {
    let item: FileItem
    var size: CGFloat = 36

    var body: some View {
        let t = Theme.tile(for: item)
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                .fill(t.bg)
            Image(systemName: t.icon)
                .foregroundColor(.white)
                .font(.system(size: size * 0.46, weight: .semibold))
        }
        .frame(width: size, height: size)
    }
}
