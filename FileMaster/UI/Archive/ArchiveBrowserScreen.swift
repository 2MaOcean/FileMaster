import SwiftUI

private typealias ZipEntry = ArchiveService.ZipEntry

/// ZIP 包内直接浏览（不解压；可编辑单文件并写回）
struct ArchiveBrowserScreen: View {
    let archive: FileItem
    @Environment(\.presentationMode) private var presentationMode

    @State private var entries: [ArchiveService.ZipEntry] = []
    @State private var loading = true
    @State private var currentDir = ""          // "" = 根
    @State private var crumbs: [String] = []
    @State private var editingFile: ZipEntry?
    @State private var extractedURL: URL?
    @State private var message = ""
    @State private var showError = false
    @State private var writing = false

    private var workDir: URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("zipwork", isDirectory: true)
    }

    /// 当前目录的直接子项
    private var children: [ArchiveService.ZipEntry] {
        let prefix = currentDir.isEmpty ? "" : currentDir + "/"
        var seen = Set<String>()
        var result: [ArchiveService.ZipEntry] = []
        for e in entries where e.path.hasPrefix(prefix) {
            let rest = String(e.path.dropFirst(prefix.count))
            guard !rest.isEmpty else { continue }
            if rest.contains("/") {
                let dirName = rest.components(separatedBy: "/")[0]
                if seen.insert(dirName).inserted {
                    result.append(ArchiveService.ZipEntry(
                        path: prefix + dirName, isDirectory: true, size: 0))
                }
            } else {
                result.append(e)
            }
        }
        return result.sorted { ($0.isDirectory ? 0 : 1, $0.name) < ($1.isDirectory ? 0 : 1, $1.name) }
    }

    var body: some View {
        VStack(spacing: 0) {
            crumbBar
            if loading {
                Spacer(); ProgressView(); Spacer()
            } else if children.isEmpty {
                VStack(spacing: 10) {
                    Spacer()
                    Image(systemName: "doc.zipper").font(.system(size: 40)).foregroundColor(.secondary)
                    Text("空目录").foregroundColor(.secondary)
                    Spacer()
                }
            } else {
                List(children) { e in
                    Button {
                        if e.isDirectory {
                            currentDir = e.path
                        } else {
                            openEntry(e)
                        }
                    } label: {
                        HStack(spacing: 12) {
                            FileTileIcon(item: FileItem(
                                url: URL(fileURLWithPath: e.name), isDirectory: e.isDirectory,
                                size: e.size, modificationDate: nil, permissions: 0,
                                owner: "", group: ""))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(e.name).foregroundColor(.primary).lineLimit(1)
                                Text(e.isDirectory ? "文件夹" : ByteCountFormatter.string(fromByteCount: e.size, countStyle: .file))
                                    .font(.caption).foregroundColor(.secondary)
                            }
                            Spacer()
                        }
                    }
                    .buttonStyle(.plain)
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle(archive.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("关闭") { presentationMode.wrappedValue.dismiss() }
            }
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                if writing { ProgressView() }
                if !crumbs.isEmpty {
                    Button {
                        goUp()
                    } label: {
                        Image(systemName: "chevron.up")
                    }
                }
            }
        }
        .sheet(item: $editingFile) { entry in
            editorSheet(entry)
        }
        .alert("提示", isPresented: $showError) {
            Button("好", role: .cancel) {}
        } message: {
            Text(message)
        }
        .onAppear { load() }
    }

    private var crumbBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                Button { currentDir = ""; crumbs = [] } label: {
                    Text("ZIP 根").font(.caption)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(crumbs.isEmpty ? Theme.accentSoft : Color.clear)
                        .cornerRadius(6)
                }
                ForEach(Array(crumbs.enumerated()), id: \.offset) { idx, c in
                    Image(systemName: "chevron.right").font(.system(size: 8)).foregroundColor(.secondary)
                    Button {
                        currentDir = c
                        crumbs = Array(crumbs.prefix(idx))
                    } label: {
                        Text(c.components(separatedBy: "/").last ?? c)
                            .font(.caption)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(idx == crumbs.count - 1 ? Theme.accentSoft : Color.clear)
                            .cornerRadius(6)
                    }
                }
            }
            .padding(.horizontal, 8)
        }
        .frame(height: 34)
        .background(Color(UIColor.secondarySystemBackground))
    }

    @ViewBuilder
    private func editorSheet(_ entry: ZipEntry) -> some View {
        Group {
            if let extractedURL {
                NavigationView {
                    VStack(spacing: 0) {
                        HStack {
                            Text("编辑后点「写回 ZIP」更新压缩包")
                                .font(.caption).foregroundColor(.secondary)
                            Spacer()
                            Button {
                                writeBack(entry)
                            } label: {
                                Label("写回 ZIP", systemImage: "arrow.up.doc")
                            }
                            .disabled(writing)
                        }
                        .padding(.horizontal)
                        .padding(.vertical, 6)
                        .background(Color(UIColor.tertiarySystemBackground))
                        switch FileKind.mediaKind(of: extractedURL) {
                        case .image, .video, .audio, .pdf:
                            PreviewScreen(item: FileItem(url: extractedURL, isDirectory: false, size: entry.size,
                                                         modificationDate: nil, permissions: 0, owner: "", group: ""),
                                          showClose: false)
                        case .other:
                            TextEditorScreen(url: extractedURL, showClose: false)
                        }
                    }
                    .navigationTitle(entry.name)
                    .navigationBarTitleDisplayMode(.inline)
                }
                .navigationViewStyle(.stack)
            } else {
                ProgressView()
            }
        }
    }

    // MARK: - 操作

    private func load() {
        let url = archive.url
        Task.detached(priority: .userInitiated) {
            let list = (try? ArchiveService.zipEntries(url)) ?? []
            await MainActor.run {
                entries = list
                loading = false
                if list.isEmpty {
                    message = "无法读取压缩包内容"
                    showError = true
                }
            }
        }
    }

    private func openEntry(_ entry: ZipEntry) {
        let dir = workDir
        let url = archive.url
        Task.detached(priority: .userInitiated) {
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let dest = try ArchiveService.extractEntry(url, entryPath: entry.path, into: dir)
                await MainActor.run {
                    extractedURL = dest
                    editingFile = entry
                }
            } catch {
                await MainActor.run {
                    message = "解压失败：\(error.localizedDescription)"
                    showError = true
                }
            }
        }
    }

    private func writeBack(_ entry: ZipEntry) {
        guard let extractedURL else { return }
        writing = true
        let url = archive.url
        let path = entry.path
        let local = extractedURL
        Task.detached(priority: .userInitiated) {
            do {
                try ArchiveService.updateEntry(url, entryPath: path, from: local)
                await MainActor.run {
                    writing = false
                    message = "已写回：\(entry.name)"
                    showError = true
                }
            } catch {
                await MainActor.run {
                    writing = false
                    message = "写回失败：\(error.localizedDescription)"
                    showError = true
                }
            }
        }
    }

    private func goUp() {
        currentDir = crumbs.popLast() ?? ""
    }
}
