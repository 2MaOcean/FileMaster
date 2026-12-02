import SwiftUI

/// 回收站管理（移入 Documents/.Trash 的内容可在此恢复或清空）
struct TrashScreen: View {
    @State private var items: [FileItem] = []
    @State private var message = ""
    @State private var showError = false
    @State private var confirmClear = false

    private var trashDir: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(".Trash")
    }

    private var recoveredDir: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Recovered")
    }

    var body: some View {
        Group {
            if items.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "trash").font(.system(size: 40)).foregroundColor(.secondary)
                    Text("回收站是空的").foregroundColor(.secondary)
                }
            } else {
                List {
                    ForEach(items) { item in
                        HStack(spacing: 12) {
                            FileTileIcon(item: item)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name).lineLimit(1)
                                Text("\(item.sizeText) · \(item.dateText)")
                                    .font(.caption).foregroundColor(.secondary)
                            }
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                purge(item)
                            } label: {
                                Label("彻底删除", systemImage: "trash.slash")
                            }
                            Button {
                                restore(item)
                            } label: {
                                Label("恢复", systemImage: "arrow.uturn.backward")
                            }
                            .tint(.blue)
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle("回收站")
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("清空", role: .destructive) {
                    confirmClear = true
                }
                .disabled(items.isEmpty)
            }
        }
        .alert("清空回收站？", isPresented: $confirmClear) {
            Button("彻底删除全部", role: .destructive) { clearAll() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将永久删除 \(items.count) 项，无法恢复。")
        }
        .alert("提示", isPresented: $showError) {
            Button("好", role: .cancel) {}
        } message: {
            Text(message)
        }
        .onAppear { load() }
    }

    private func load() {
        let dir = trashDir
        Task.detached(priority: .userInitiated) {
            let list = FileBrowserModel.readDirectory(dir, showHidden: true)
            await MainActor.run { items = list }
        }
    }

    private func restore(_ item: FileItem) {
        let dir = recoveredDir
        Task.detached(priority: .userInitiated) {
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let dest = FileOperations.uniqueDestination(for: item.url, in: dir)
                try FileManager.default.moveItem(at: item.url, to: dest)
                await MainActor.run {
                    message = "已恢复到 Documents/Recovered/\(dest.lastPathComponent)"
                    showError = true
                    load()
                }
            } catch {
                await MainActor.run {
                    message = "恢复失败：\(error.localizedDescription)"
                    showError = true
                }
            }
        }
    }

    private func purge(_ item: FileItem) {
        Task.detached(priority: .userInitiated) {
            do {
                try FileOperations.delete([item.url])
                await MainActor.run { load() }
            } catch {
                await MainActor.run {
                    message = "删除失败：\(error.localizedDescription)"
                    showError = true
                }
            }
        }
    }

    private func clearAll() {
        let all = items.map(\.url)
        Task.detached(priority: .userInitiated) {
            do {
                try FileOperations.delete(all)
                await MainActor.run { load() }
            } catch {
                await MainActor.run {
                    message = "清空失败：\(error.localizedDescription)"
                    showError = true
                }
            }
        }
    }
}
