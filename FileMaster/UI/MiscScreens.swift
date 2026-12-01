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

    private var appVersion: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        return "v\(v)"
    }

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

            if appState.privilege == .sandbox {
                darkswordSection
            } else {
                unlockedSection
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
                HStack { Text("版本"); Spacer(); Text("\(appVersion) · Darksword 模块").foregroundColor(.secondary) }
                Text("类 MT 管理器。权限通道：TrollStore（系统级）/ 越狱（root）/ 沙盒模式（默认）。沙盒模式下可在下方尝试 Darksword 内核提权（可选、实验性）。")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
        }
        .navigationTitle("设置")
        .confirmationDialog(
            "在你自己的设备上尝试 Darksword 内核提权？",
            isPresented: $appState.showDarkswordConfirm,
            titleVisibility: .visible
        ) {
            Button("尝试提权", role: .destructive) { appState.runDarksword() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将运行公开的内核漏洞利用（DarkSword）。失败会自动降级回沙盒模式，但极端情况下可能触发内核崩溃并重启设备。请仅用于你本人拥有并同意操作的设备。")
        }
    }

    // MARK: - Darksword 提权（沙盒模式）

    private var darkswordSection: some View {
        Section(header: Text("Darksword 提权（实验性）")) {
            let (supported, reason) = DarkswordCompat.check()

            HStack {
                Image(systemName: supported ? "checkmark.seal" : "xmark.seal")
                    .foregroundColor(supported ? .green : .secondary)
                Text(supported ? "设备兼容：\(reason)" : "当前设备不适用：\(reason)")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }

            if appState.darkswordPhase == .running {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: appState.darkswordProgress)
                    Text("内核利用进行中，请保持 App 在前台…")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
                .padding(.vertical, 2)
            } else {
                Button {
                    appState.showDarkswordConfirm = true
                } label: {
                    Label(
                        appState.darkswordPhase == .failed ? "重新尝试提权" : "尝试 Darksword 提权",
                        systemImage: "bolt.shield"
                    )
                }
                .disabled(!supported)

                Text("来源：opa334/darksword-kexploit 与 rooootdev/lara（kexploit 层为 AGPL-3.0）。仅用于你本人拥有并同意操作的设备。成功后本 App 获得全盘读写能力，直到下次重启。")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }

            if appState.darkswordPhase == .partial {
                Label("部分成功：内核读写已建立，root 未完成，详见日志。", systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundColor(.orange)
            }
            if appState.darkswordPhase == .failed {
                Label("本次提权失败，可重试；连续失败建议放弃（对设备无损害）。", systemImage: "xmark.octagon")
                    .font(.footnote)
                    .foregroundColor(.red)
            }
            if !appState.darkswordLog.isEmpty {
                NavigationLink("查看 exploit 日志") {
                    DarkswordLogView(log: appState.darkswordLog)
                }
            }
        }
    }

    // MARK: - 提权后已解锁的现有功能

    private var unlockedSection: some View {
        Section(header: Text("已解锁（root / 系统级）")) {
            Label("全盘文件浏览与编辑", systemImage: "externaldrive.badge.timemachine")
            Label("应用管理：用户与系统 App、数据容器", systemImage: "square.grid.2x2")
            Label("命令执行器（root shell）", systemImage: "terminal")
            Label("LAN 共享 / 压缩 / Hex 等工具全盘可用", systemImage: "wrench.and.screwdriver")
                .font(.callout)
        }
    }
}

struct DarkswordLogView: View {
    let log: String

    var body: some View {
        ScrollView {
            Text(log.isEmpty ? "暂无日志" : log)
                .font(.system(size: 11, design: .monospaced))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .textSelection(.enabled)
        }
        .navigationTitle("Darksword 日志")
        .navigationBarTitleDisplayMode(.inline)
    }
}
