import SwiftUI

enum FileKind {
    static func systemImage(for item: FileItem) -> (name: String, color: Color) {
        if item.isDirectory { return ("folder.fill", .blue) }
        return byExtension(item.url.pathExtension.lowercased())
    }

    static func byExtension(_ ext: String) -> (name: String, color: Color) {
        switch ext {
        case "png", "jpg", "jpeg", "gif", "webp", "heic", "bmp", "tiff":
            return ("photo.fill", .green)
        case "mp3", "m4a", "aac", "wav", "flac":
            return ("music.note", .purple)
        case "mp4", "mov", "m4v":
            return ("video.fill", .pink)
        case "pdf":
            return ("doc.richtext.fill", .red)
        case "zip", "tar", "gz", "tgz", "bz2", "xz", "7z":
            return ("doc.zipper", .orange)
        case "swift", "m", "h", "c", "cpp", "py", "js", "ts", "java", "kt", "rs", "go", "sh", "lua":
            return ("chevron.left.forwardslash.chevron.right", .teal)
        case "json", "xml", "yml", "yaml", "csv", "html", "css":
            return ("curlybraces", .mint)
        case "plist", "mobileconfig", "entitlements":
            return ("gearshape.fill", .gray)
        case "ipa", "deb", "dylib", "a", "o", "so", "dll":
            return ("shippingbox.fill", .brown)
        case "ttf", "otf":
            return ("textformat", .indigo)
        case "txt", "log", "md", "":
            return ("doc.plaintext.fill", .gray)
        default:
            return ("doc.fill", .gray)
        }
    }

    enum MediaKind { case image, video, audio, pdf, other }

    static func mediaKind(of url: URL) -> MediaKind {
        switch url.pathExtension.lowercased() {
        case "png", "jpg", "jpeg", "gif", "webp", "heic", "bmp", "tiff":
            return .image
        case "mp4", "mov", "m4v":
            return .video
        case "mp3", "m4a", "aac", "wav", "flac":
            return .audio
        case "pdf":
            return .pdf
        default:
            return .other
        }
    }
}
