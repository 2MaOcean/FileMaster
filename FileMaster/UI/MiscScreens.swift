import SwiftUI

struct FavoritesView: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        List {
            if appState.bookmarks.isEmpty {
                Text("暂无收藏。在文件长按菜单或属性页里可添加。")
                    .foregroundColor(.secondary)
                    .font(.footnote)
            }
            ForEach(appState.bookmarks, id: \.self) { url in
                NavigationLink {
                    FileListView(startAt: url)
                } label: {
                    Label(url.path, systemImage: "folder.fill")
                        .font(.footnote)
                        .lineLimit(1)
                }
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) {
                        appState.toggleBookmark(url)
                    } label: {
                        Label("删除", systemImage: "trash")
                    }
                }
            }
        }
        .navigationTitle("收藏")
        .listStyle(.insetGrouped)
    }
}

struct SettingsView: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        Form {
            Section(header: Text("运行环境")) {
                HStack {
                    Image(systemName: "shield.lefthalf.filled")
                        .foregroundColor(.accentColor)
                    Text(appState.privilege.label)
                }
                Text(appState.privilege.detail)
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }

            Section(header: Text("最近打开")) {
                if appState.recentFiles.isEmpty {
                    Text("无").foregroundColor(.secondary)
                }
                ForEach(appState.recentFiles, id: \.self) { url in
                    NavigationLink {
                        FileListView(startAt: url.deletingLastPathComponent())
                    } label: {
                        Text(url.path)
                            .font(.footnote)
                            .lineLimit(1)
                    }
                }
                if !appState.recentFiles.isEmpty {
                    Button("清空最近记录", role: .destructive) {
                        appState.clearRecent()
                    }
                }
            }

            Section(header: Text("关于")) {
                HStack { Text("版本"); Spacer(); Text("0.1.0（核心功能版）").foregroundColor(.secondary) }
                Text("类 MT 管理器 · 双通道：TrollStore（免越狱系统级）/ 越狱（root）。普通环境自动降级为沙盒模式。App 本体不含任何提权代码。")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
        }
        .navigationTitle("设置")
    }
}
