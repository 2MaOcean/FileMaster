import SwiftUI
import UniformTypeIdentifiers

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
    @State private var hasKC = DarkswordBridge.hasKernelcacheFile()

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

            if appState.privilege == .sandbox || appState.darkswordPhase == .hybrid {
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
        .fileImporter(
            isPresented: $showKCImporter,
            allowedContentTypes: [.data],
            allowsMultipleSelection: false
        ) { result in
            guard case .success(let urls) = result, let src = urls.first else { return }
            let secured = src.startAccessingSecurityScopedResource()
            defer { if secured { src.stopAccessingSecurityScopedResource() } }
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let dst = docs.appendingPathComponent("kernelcache")
            try? FileManager.default.removeItem(at: dst)
            do {
                try FileManager.default.copyItem(at: src, to: dst)
                // 清掉旧偏移缓存，强制用新缓存重新解析
                let d = UserDefaults.standard
                for k in d.dictionaryRepresentation().keys where k.hasPrefix("lara.") {
                    d.removeObject(forKey: k)
                }
                hasKC = true
            } catch {
                // 拷贝失败保持原状态
            }
        }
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

    // MARK: - Darksword 提权（两段式：混合模式 → 可选 Root）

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
            } else if appState.privilege == .sandbox {
                kernelcacheRows

                Button {
                    appState.showDarkswordConfirm = true
                } label: {
                    Label(
                        appState.darkswordPhase == .failed ? "重新尝试（混合模式）" : "进入混合模式（解除沙盒）",
                        systemImage: "bolt.shield"
                    )
                }
                .disabled(!supported)

                Text("第一段：运行公开内核利用（来源 opa334/darksword-kexploit、rooootdev/lara，AGPL-3.0）并解除本进程沙盒。成功后即为混合模式：无沙盒 + 保持应用身份，用户域（应用包 / 数据容器 / /var/mobile）可读可写。仅用于你本人拥有并同意操作的设备。")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            } else if appState.darkswordPhase == .hybrid {
                Button {
                    appState.showDarkswordConfirm = true
                } label: {
                    Label(
                        appState.darkswordPhase == .failed ? "重新尝试（混合模式）" : "进入混合模式（解除沙盒）",
                        systemImage: "bolt.shield"
                    )
                }
                .disabled(!supported)

                Text("第一段：运行公开内核利用（来源 opa334/darksword-kexploit、rooootdev/lara，AGPL-3.0）并解除本进程沙盒。成功后即为混合模式：无沙盒 + 保持应用身份，用户域（应用包 / 数据容器 / /var/mobile）可读可写。仅用于你本人拥有并同意操作的设备。")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            } else if appState.darkswordPhase == .hybrid {
                Label("混合模式已就绪：无沙盒读写用户域。", systemImage: "checkmark.seal")
                    .font(.footnote)
                    .foregroundColor(.green)
                Button {
                    appState.elevateToRoot()
                } label: {
                    Label("升级到 Root（可选）", systemImage: "arrow.up.circle")
                }
                Text("第二段：换用 launchd 凭据获得 uid 0，覆盖 root 专属路径（系统数据库等）。失败会退回混合模式。")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }

            if appState.darkswordPhase == .partial {
                Label("内核读写已建立，但沙盒解除未通过验证，详见日志。", systemImage: "exclamationmark.triangle")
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

    // MARK: - 内核缓存（离线提权）

    @State private var showKCImporter = false

    @ViewBuilder
    private var kernelcacheRows: some View {
        HStack {
            Image(systemName: hasKC ? "checkmark.circle" : "arrow.down.circle")
                .foregroundColor(hasKC ? .green : .secondary)
            Text(hasKC ? "内核缓存已就绪（离线可用）" : "无本地内核缓存：将尝试联网下载")
                .font(.footnote)
                .foregroundColor(.secondary)
        }
        Button {
            showKCImporter = true
        } label: {
            Label("导入内核缓存（kernelcache 文件）", systemImage: "square.and.arrow.down")
        }
        Text("本版本已内置 iPad10（iPad13,18/19，iOS 18.5）缓存。其他设备：电脑访问 ipsw.me 下载对应固件，提取 kernelcache 后经文件 App / 此按钮导入。")
            .font(.caption2)
            .foregroundColor(.secondary)
    }

    // MARK: - 提权后已解锁的现有功能

    private var unlockedSection: some View {
        Section(header: Text("已解锁（无沙盒）")) {
            Label("全盘文件浏览与编辑（含写入）", systemImage: "externaldrive.badge.timemachine")
            Label("应用管理：应用包与数据容器可读可写", systemImage: "square.grid.2x2")
            Label("命令执行器（提权 shell）", systemImage: "terminal")
            Label("LAN 共享 / 压缩 / Hex 等工具全盘可用", systemImage: "wrench.and.screwdriver")
                .font(.callout)
            if appState.privilege == .elevated {
                Text("当前为混合模式：root 专属路径（如 /var/db、系统卷）受限，可在 Darksword 区块升级。")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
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
