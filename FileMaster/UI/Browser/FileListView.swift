import SwiftUI
import UIKit

/// 主文件浏览器。
struct FileListView: View {
    @EnvironmentObject var appState: AppState
    @StateObject private var model: FileBrowserModel

    @State private var clipboard: ClipboardContent?
    @State private var searchText = ""
    @State private var searchResults: [FileItem]?
    @State private var searchTask: Task<Void, Never>?

    @State private var errorText = ""
    @State private var showError = false

    @State private var showNewEntry = false
    @State private var newEntryIsFolder = true
    @State private var newEntryName = ""

    @State private var renameTarget: FileItem?
    @State private var renameText = ""

    @State private var propsTarget: FileItem?
    @State private var editorTarget: EditorTarget?
    @State private var previewTarget: FileItem?
    @State private var hexTarget: FileItem?
    @State private var compressTargets: [URL] = []
    @State private var showCompressChoice = false
    @State private var ipaToolTarget: FileItem?
    @State private var machOTarget: FileItem?
    @State private var compareTarget: FileItem?
    @State private var shareTarget: ShareTarget?
    @State private var fontTarget: FileItem?
    @State private var zipBrowseTarget: FileItem?
    @State private var syntaxTarget: FileItem?
    @State private var openInTarget: FileItem?
    @State private var showBatchRename = false
    @State private var batchRenameFiles: [URL] = []
    @State private var tabs: [URL] = []
    @State private var activeTab = 0

    init(startAt: URL? = nil) {
        _model = StateObject(wrappedValue: FileBrowserModel(startAt: startAt))
    }

    private var displayed: [FileItem] {
        searchResults ?? model.displayedItems
    }

    private var title: String {
        model.path.path == "/" ? "/" : model.path.lastPathComponent
    }

    private var mainContent: some View {
        VStack(spacing: 0) {
            tabBar
            BreadcrumbBar(
                breadcrumb: model.breadcrumb,
                canGoUp: model.canGoUp,
                onJump: { clearSearch(); model.navigate(to: $0) },
                onUp: { clearSearch(); model.goUp() }
            )
            listContent
            bottomBar
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbarContent }
        .searchable(
            text: $searchText,
            placement: .navigationBarDrawer(displayMode: .automatic),
            prompt: "递归搜索当前目录"
        )
    }

    var body: some View {
        mainContent
            .onAppear {
                if tabs.isEmpty { tabs = [model.path] }
            }
            .onReceive(model.$path) { p in
                if activeTab < tabs.count { tabs[activeTab] = p }
            }
            .onChange(of: searchText) { q in scheduleSearch(q) }
            .refreshable { clearSearch(); model.reload() }
            .alert("操作失败", isPresented: $showError) {
                Button("好", role: .cancel) {}
            } message: {
                Text(errorText)
            }
            .sheet(isPresented: $showNewEntry) { nameEntrySheet }
            .sheet(item: $renameTarget) { target in renameSheet(target) }
            .sheet(item: $propsTarget) { FileInfoSheet(item: $0) }
            .sheet(item: $editorTarget) { TextEditorScreen(url: $0.url) }
            .sheet(item: $previewTarget) { PreviewScreen(item: $0) }
            .sheet(item: $hexTarget) { HexScreen(item: $0) }
            .sheet(item: $fontTarget) { FontPreviewScreen(item: $0) }
            .sheet(item: $zipBrowseTarget) { ArchiveBrowserScreen(archive: $0) }
            .sheet(item: $syntaxTarget) { SyntaxViewerScreen(item: $0) }
            .sheet(item: $openInTarget) { OpenInView(url: $0.url) }
            .sheet(isPresented: $showBatchRename) {
                RenameBatchScreen(files: batchRenameFiles, onDone: { model.reload() })
            }
            .sheet(item: $ipaToolTarget) { IpaToolboxScreen(item: $0) }
            .sheet(item: $machOTarget) { MachOViewerScreen(item: $0) }
            .sheet(item: $compareTarget) { CompareScreen(first: $0) }
            .sheet(item: $shareTarget) { t in ShareSheet(items: t.urls) }
            .confirmationDialog(
                "压缩所选（\(compressTargets.count) 项）",
                isPresented: $showCompressChoice
            ) {
                Button("ZIP") { doCompress(.zip) }
                Button("TAR.GZ") { doCompress(.tarGz) }
                Button("取消", role: .cancel) {}
            }
    }

    // MARK: - 列表

    @ViewBuilder private var listContent: some View {
        if model.isLoading && model.items.isEmpty {
            Spacer()
            ProgressView()
            Spacer()
        } else if displayed.isEmpty {
            VStack(spacing: 12) {
                Spacer()
                Image(systemName: searchResults != nil ? "magnifyingglass" : "folder.open")
                    .font(.system(size: 40))
                    .foregroundColor(.secondary)
                Text(searchResults != nil ? "无匹配结果" : "空目录")
                    .foregroundColor(.secondary)
                if searchResults != nil {
                    Button("清除搜索") { clearSearch() }
                }
                Spacer()
            }
            .frame(maxWidth: .infinity)
        } else {
            List {
                if searchResults != nil {
                    Section(header: Text("搜索结果（\(displayed.count)）")) {
                        ForEach(displayed) { row(for: $0) }
                    }
                } else {
                    ForEach(displayed) { row(for: $0) }
                }
            }
            .listStyle(.plain)
        }
    }

    private func rowSubtitle(_ item: FileItem) -> String {
        if item.isDirectory {
            return "\(item.permissionsText)  \(item.owner):\(item.group)"
        }
        return "\(item.sizeText)  \(item.dateText)"
    }

    private func row(for item: FileItem) -> some View {
        let selected = model.selection.contains(item.url)
        return Button {
            handleTap(item)
        } label: {
            HStack(spacing: 12) {
                if model.isMultiSelect {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundColor(selected ? Theme.accent : .secondary)
                }
                FileTileIcon(item: item)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name)
                        .font(.body)
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    Text(rowSubtitle(item))
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if !item.isDirectory && !model.isMultiSelect {
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundColor(.secondary.opacity(0.45))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onDrag {
            NSItemProvider(contentsOf: item.url) ?? NSItemProvider()
        }
        .contextMenu { contextMenu(for: item) }
    }

    // MARK: - 工具栏

    @ToolbarContentBuilder private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .navigationBarLeading) {
            if model.isMultiSelect {
                Button("取消") { model.clearSelection() }
            } else {
                Button {
                    model.isMultiSelect = true
                } label: {
                    Image(systemName: "checkmark.circle")
                }
            }
        }
        ToolbarItemGroup(placement: .navigationBarTrailing) {
            if model.isMultiSelect {
                Button("全选") { model.selectAll() }
            } else {
                sortMenu
                newMenu
            }
        }
    }

    private var sortMenu: some View {
        Menu {
            Picker("排序", selection: $model.sortField) {
                ForEach(SortField.allCases) { f in
                    Text(f.label).tag(f)
                }
            }
            Button(model.sortAscending ? "改为降序" : "改为升序") {
                model.sortAscending.toggle()
            }
            Button(model.showHidden ? "隐藏以 . 开头的文件" : "显示隐藏文件") {
                model.showHidden.toggle()
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down")
        }
    }

    private var newMenu: some View {
        Menu {
            Button {
                newEntryIsFolder = true
                newEntryName = ""
                showNewEntry = true
            } label: {
                Label("新建文件夹", systemImage: "folder.badge.plus")
            }
            Button {
                newEntryIsFolder = false
                newEntryName = ""
                showNewEntry = true
            } label: {
                Label("新建文件", systemImage: "doc.badge.plus")
            }
        } label: {
            Image(systemName: "plus")
        }
    }

    // MARK: - 标签栏

    private var tabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(tabs.enumerated()), id: \.offset) { idx, url in
                    HStack(spacing: 4) {
                        Button {
                            switchTab(idx)
                        } label: {
                            Text(url.path == "/" ? "/" : (url.lastPathComponent.isEmpty ? "/" : url.lastPathComponent))
                                .font(.caption)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(idx == activeTab ? Theme.accentSoft : Color(UIColor.tertiarySystemBackground))
                                .cornerRadius(6)
                        }
                        if idx == activeTab, tabs.count > 1 {
                            Button {
                                closeTab(idx)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                }
                Button {
                    addTab()
                } label: {
                    Image(systemName: "plus")
                        .font(.caption)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .background(Color(UIColor.tertiarySystemBackground))
                        .cornerRadius(6)
                }
            }
            .padding(.horizontal, 8)
        }
        .frame(height: 30)
        .background(Color(UIColor.secondarySystemBackground))
    }

    private func switchTab(_ idx: Int) {
        guard idx < tabs.count else { return }
        activeTab = idx
        clearSearch()
        model.navigate(to: tabs[idx])
    }

    private func addTab() {
        tabs.append(model.path)
        activeTab = tabs.count - 1
    }

    private func closeTab(_ idx: Int) {
        guard tabs.count > 1, idx < tabs.count else { return }
        tabs.remove(at: idx)
        activeTab = max(0, min(activeTab, tabs.count - 1))
        if activeTab < tabs.count {
            model.navigate(to: tabs[activeTab])
        }
    }

    // MARK: - 底部操作条

    @ViewBuilder private var bottomBar: some View {
        if model.isMultiSelect {
            HStack(spacing: 18) {
                Button("复制") {
                    clipboard = ClipboardContent(mode: .copy, urls: Array(model.selection))
                    model.clearSelection()
                }
                Button("剪切") {
                    clipboard = ClipboardContent(mode: .cut, urls: Array(model.selection))
                    model.clearSelection()
                }
                Button("压缩") {
                    compressTargets = Array(model.selection)
                    showCompressChoice = true
                }
                Button("重命名") {
                    batchRenameFiles = Array(model.selection).sorted { $0.path < $1.path }
                    showBatchRename = true
                    model.clearSelection()
                }
                Button("分享") {
                    shareTarget = ShareTarget(urls: Array(model.selection).sorted { $0.path < $1.path })
                    model.clearSelection()
                }
                Button("删除", role: .destructive) {
                    deleteItems(Array(model.selection))
                }
                Spacer()
                Text("已选 \(model.selection.count) 项")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal)
            .padding(.vertical, 10)
            .background(Color(UIColor.secondarySystemBackground))
        } else if let clip = clipboard {
            HStack {
                Text("\(clip.urls.count) 项已\(clip.mode == .copy ? "复制" : "剪切")")
                    .font(.footnote)
                Spacer()
                Button("粘贴") { paste() }
                Button("清除", role: .destructive) { self.clipboard = nil }
            }
            .buttonStyle(.borderless)
            .padding(.horizontal)
            .padding(.vertical, 10)
            .background(Color(UIColor.tertiarySystemBackground))
        }
    }

    // MARK: - 弹层

    private var nameEntrySheet: some View {
        NavigationView {
            Form {
                TextField(newEntryIsFolder ? "文件夹名称" : "文件名称", text: $newEntryName)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
            }
            .navigationTitle(newEntryIsFolder ? "新建文件夹" : "新建文件")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showNewEntry = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("创建") { createEntry() }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func renameSheet(_ target: FileItem) -> some View {
        NavigationView {
            Form {
                TextField("新名称", text: $renameText)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
            }
            .navigationTitle("重命名")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { renameTarget = nil }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("确定") { applyRename(target) }
                }
            }
        }
        .navigationViewStyle(.stack)
        .onAppear { renameText = target.name }
    }

    // MARK: - 交互

    private func handleTap(_ item: FileItem) {
        if model.isMultiSelect {
            model.toggleSelection(item)
            return
        }
        if item.isDirectory {
            clearSearch()
            model.navigate(to: item.url)
        } else {
            openFile(item)
        }
    }

    private var trashRoot: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(".Trash")
    }

    private func openFile(_ item: FileItem) {
        appState.noteRecent(item.url)
        let ext = item.url.pathExtension.lowercased()
        if ["ttf", "otf"].contains(ext) {
            fontTarget = item
            return
        }
        if ext == "zip" {
            zipBrowseTarget = item
            return
        }
        if ["7z", "rar"].contains(ext) {
            extractArchive(item)   // 7z/RAR：p7zip 解码，双击即解压到当前目录
            return
        }
        if SyntaxHighlighter.lang(for: ext) != .none {
            syntaxTarget = item
            return
        }
        switch FileKind.mediaKind(of: item.url) {
        case .image, .video, .audio, .pdf:
            previewTarget = item
        case .other:
            editorTarget = EditorTarget(url: item.url)
        }
    }

    @ViewBuilder private func contextMenu(for item: FileItem) -> some View {
        if item.isDirectory {
            Button { clearSearch(); model.navigate(to: item.url) } label: {
                Label("打开", systemImage: "folder")
            }
        } else {
            Button { openFile(item) } label: {
                Label("打开", systemImage: "doc")
            }
        }
        Button {
            appState.toggleBookmark(item.url)
        } label: {
            Label(appState.isBookmarked(item.url) ? "取消收藏" : "收藏",
                  systemImage: appState.isBookmarked(item.url) ? "star.fill" : "star")
        }
        Button {
            shareTarget = ShareTarget(urls: [item.url])
        } label: {
            Label("分享…", systemImage: "square.and.arrow.up")
        }
        Button {
            model.isMultiSelect = true
            model.selection.insert(item.url)
        } label: {
            Label("多选", systemImage: "checkmark.circle")
        }
        Button {
            renameTarget = item
            renameText = item.name
        } label: {
            Label("重命名", systemImage: "pencil")
        }
        Button {
            propsTarget = item
        } label: {
            Label("属性", systemImage: "info.circle")
        }
        if !item.isDirectory {
            Button { hexTarget = item } label: {
                Label("Hex 查看", systemImage: "number")
            }
            if item.url.pathExtension.lowercased() == "ipa" {
                Button { ipaToolTarget = item } label: {
                    Label("IPA 工具箱", systemImage: "shippingbox")
                }
            }
            if MachOParser.looksLikeMachO(item.url) {
                Button { machOTarget = item } label: {
                    Label("Mach-O 查看", systemImage: "memorychip")
                }
            }
            Button { compareTarget = item } label: {
                Label("与另一文件比较", systemImage: "square.split.2x1")
            }
            if item.url.pathExtension.lowercased() == "zip" {
                Button { zipBrowseTarget = item } label: {
                    Label("浏览压缩包", systemImage: "doc.zipper")
                }
            }
            Button { openInTarget = item } label: {
                Label("用其他应用打开", systemImage: "square.and.arrow.up.on.square")
            }
        }
        if ArchiveService.isArchive(item) {
            Button { extractArchive(item) } label: {
                Label("解压到当前目录", systemImage: "arrow.down.doc")
            }
        }
        Button {
            compressTargets = [item.url]
            showCompressChoice = true
        } label: {
            Label("压缩…", systemImage: "doc.zipper")
        }
        Divider()
        Button(role: .destructive) {
            deleteItems([item.url])
        } label: {
            Label("删除", systemImage: "trash")
        }
    }

    // MARK: - 操作

    private func createEntry() {
        let name = newEntryName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        let target = model.path.appendingPathComponent(name)
        let isFolder = newEntryIsFolder
        showNewEntry = false
        Task.detached(priority: .userInitiated) {
            do {
                if isFolder {
                    try FileOperations.createFolder(at: target)
                } else {
                    try FileOperations.createFile(at: target)
                }
                await MainActor.run { model.reload() }
            } catch {
                await MainActor.run { fail(error) }
            }
        }
    }

    private func applyRename(_ target: FileItem) {
        let newName = renameText
        renameTarget = nil
        Task.detached(priority: .userInitiated) {
            do {
                try FileOperations.rename(target.url, to: newName)
                await MainActor.run { model.reload() }
            } catch {
                await MainActor.run { fail(error) }
            }
        }
    }

    private func deleteItems(_ urls: [URL]) {
        let trash = trashRoot
        Task.detached(priority: .userInitiated) {
            do {
                try FileOperations.moveToTrash(urls, trashRoot: trash)
                await MainActor.run {
                    model.clearSelection()
                    model.reload()
                }
            } catch {
                await MainActor.run { fail(error) }
            }
        }
    }

    private func paste() {
        guard let clip = clipboard else { return }
        let target = model.path
        let mode = clip.mode
        Task.detached(priority: .userInitiated) {
            do {
                switch mode {
                case .copy:
                    try FileOperations.copy(clip.urls, to: target)
                case .cut:
                    try FileOperations.move(clip.urls, to: target)
                }
                await MainActor.run {
                    if mode == .cut { clipboard = nil }
                    model.reload()
                }
            } catch {
                await MainActor.run { fail(error) }
            }
        }
    }

    private enum CompressFormat { case zip, tarGz }

    private func doCompress(_ format: CompressFormat) {
        let targets = compressTargets
        let dir = model.path
        guard !targets.isEmpty else { return }
        Task.detached(priority: .userInitiated) {
            do {
                switch format {
                case .zip: try ArchiveService.createZip(files: targets, into: dir)
                case .tarGz: try ArchiveService.createTarGz(files: targets, into: dir)
                }
                await MainActor.run { model.reload() }
            } catch {
                await MainActor.run { fail(error) }
            }
        }
    }

    private func extractArchive(_ item: FileItem) {
        let dir = model.path
        Task.detached(priority: .userInitiated) {
            do {
                _ = try ArchiveService.extract(item.url, into: dir)
                await MainActor.run { model.reload() }
            } catch {
                await MainActor.run { fail(error) }
            }
        }
    }

    private func scheduleSearch(_ query: String) {
        searchTask?.cancel()
        if query.trimmingCharacters(in: .whitespaces).isEmpty {
            searchResults = nil
            return
        }
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            if Task.isCancelled { return }
            let results = await model.search(query)
            if Task.isCancelled { return }
            searchResults = results
        }
    }

    private func clearSearch() {
        searchText = ""
        searchResults = nil
        searchTask?.cancel()
    }

    private func fail(_ error: Error) {
        errorText = error.localizedDescription
        showError = true
    }
}

/// 面包屑路径条
struct BreadcrumbBar: View {
    let breadcrumb: [(name: String, url: URL)]
    let canGoUp: Bool
    let onJump: (URL) -> Void
    let onUp: () -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    Button(action: onUp) {
                        Image(systemName: "chevron.up")
                            .font(.caption)
                            .frame(width: 30, height: 30)
                    }
                    .disabled(!canGoUp)
                    .id(-1)

                    ForEach(Array(breadcrumb.enumerated()), id: \.offset) { idx, crumb in
                        Button { onJump(crumb.url) } label: {
                            Text(crumb.name)
                                .font(.caption)
                                .lineLimit(1)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(
                                    idx == breadcrumb.count - 1
                                        ? Color.accentColor.opacity(0.15)
                                        : Color.clear
                                )
                                .cornerRadius(6)
                        }
                        .id(idx)
                        if idx != breadcrumb.count - 1 {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 8))
                                .foregroundColor(.secondary)
                        }
                    }
                }
                .padding(.horizontal, 8)
            }
            .frame(height: 34)
            .background(Color(UIColor.secondarySystemBackground))
            .onChange(of: breadcrumb.count) { _ in
                proxy.scrollTo(breadcrumb.count - 1, anchor: .trailing)
            }
        }
    }
}
