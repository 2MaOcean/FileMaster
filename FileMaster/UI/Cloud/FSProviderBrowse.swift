import SwiftUI
import UniformTypeIdentifiers

// MARK: - 「文件」App 位置的持久化（security-scoped bookmark）

enum FSProviderStore {
    static let key = "cloud.fsprovider.bookmarks"

    struct Entry: Codable, Identifiable, Hashable {
        let name: String
        let bookmark: Data
        var id: String { name + "-\(bookmark.count)" }
    }

    static func all() -> [Entry] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let list = try? JSONDecoder().decode([Entry].self, from: data) else {
            return []
        }
        return list
    }

    static func save(_ list: [Entry]) {
        if let data = try? JSONEncoder().encode(list) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    static func resolve(_ entry: Entry) -> URL? {
        var stale = false
        return try? URL(resolvingBookmarkData: entry.bookmark,
                        options: [],
                        relativeTo: nil,
                        bookmarkDataIsStale: &stale)
    }
}

// MARK: - 系统 document browser（浏览「文件」App 的所有位置）

struct FolderPickerView: UIViewControllerRepresentable {
    let onPick: (URL) -> Void
    let onCancel: () -> Void
    @Environment(\.presentationMode) private var presentationMode

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIViewController(context: Context) -> UIDocumentBrowserViewController {
        let browser = UIDocumentBrowserViewController(forOpening: [UTType.folder])
        browser.allowsDocumentCreation = false
        browser.allowsPickingMultipleItems = false
        browser.delegate = context.coordinator
        return browser
    }

    func updateUIViewController(_ uiViewController: UIDocumentBrowserViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentBrowserViewControllerDelegate {
        let parent: FolderPickerView
        init(_ parent: FolderPickerView) {
            self.parent = parent
        }

        func documentBrowser(_ controller: UIDocumentBrowserViewController, didPickDocumentsAt documentURLs: [URL]) {
            if let url = documentURLs.first {
                parent.onPick(url)
            }
            parent.presentationMode.wrappedValue.dismiss()
        }

        func documentBrowserWasCancelled(_ controller: UIDocumentBrowserViewController) {
            parent.onCancel()
            parent.presentationMode.wrappedValue.dismiss()
        }
    }
}

// MARK: - 打开已保存的位置（目录 → 浏览；文件 → 原地打开编辑/预览）

struct FSProviderBrowserScreen: View {
    let entry: FSProviderStore.Entry
    @State private var opened: URL?
    @State private var isDirectory = true

    var body: some View {
        Group {
            if let opened {
                if isDirectory {
                    FileListView(startAt: opened)
                } else {
                    FSFileOpenScreen(url: opened)
                }
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "link.badge.plus").font(.largeTitle).foregroundColor(.secondary)
                    Text("该位置已失效，请到「网盘」页重新选择一次")
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
        }
        .navigationTitle(entry.name)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if opened == nil, let url = FSProviderStore.resolve(entry) {
                _ = url.startAccessingSecurityScopedResource()
                var isDirV: ObjCBool = false
                FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirV)
                isDirectory = isDirV.boolValue
                opened = url
            }
        }
    }
}

/// 原地链接的文件：按类型打开（编辑/预览），保存直接写回原位置
struct FSFileOpenScreen: View {
    let url: URL

    var body: some View {
        Group {
            switch FileKind.mediaKind(of: url) {
            case .image, .video, .audio, .pdf:
                PreviewScreen(item: FileItem(url: url, isDirectory: false, size: 0,
                                             modificationDate: nil, permissions: 0,
                                             owner: "", group: ""),
                              showClose: false)
            case .other:
                TextEditorScreen(url: url, showClose: false)
            }
        }
        .navigationTitle(url.lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
    }
}
