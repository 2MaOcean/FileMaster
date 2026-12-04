import SwiftUI

/// IPA 工具箱（对应 MT 的 APK 编辑功能，iOS 化）
/// 解包 → 浏览/改 Info.plist、换资源 → 重打包；展示 entitlements 与 Mach-O 信息
struct IpaToolboxScreen: View {
    let item: FileItem
    @Environment(\.presentationMode) private var presentationMode
    @EnvironmentObject var appState: AppState

    @State private var appDir: URL?
    @State private var summary: AppSummary?
    @State private var machInfo: MachOInfo?
    @State private var entitlementsText: String?
    @State private var appSizeText = ""
    @State private var iconImage: UIImage?
    @State private var errorText = ""
    @State private var failed = false
    @State private var repacking = false
    @State private var repackResult = ""
    @State private var showRepackDone = false
    @State private var showOpenBrowser = false

    var body: some View {
        NavigationView {
            Group {
                if failed {
                    VStack(spacing: 10) {
                        Image(systemName: "shippingbox.and.arrow.backward").font(.largeTitle).foregroundColor(.orange)
                        Text(errorText).foregroundColor(.secondary).multilineTextAlignment(.center)
                    }.padding()
                } else if let appDir, let summary {
                    content(appDir: appDir, summary: summary)
                } else {
                    ProgressView("解包中…")
                }
            }
            .navigationTitle("IPA 工具箱")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { presentationMode.wrappedValue.dismiss() }
                }
            }
            .alert("重打包完成", isPresented: $showRepackDone) {
                Button("好", role: .cancel) {}
            } message: {
                Text(repackResult)
            }
            .background(
                NavigationLink(destination: browserDestination, isActive: $showOpenBrowser) {
                    EmptyView()
                }.hidden()
            )
            .onAppear { load() }
        }
        .navigationViewStyle(.stack)
    }

    @ViewBuilder
    private var browserDestination: some View {
        if let appDir {
            FileListView(startAt: appDir)
        }
    }

    @ViewBuilder
    private func content(appDir: URL, summary: AppSummary) -> some View {
        List {
            Section {
                HStack(spacing: 14) {
                    if let iconImage {
                        Image(uiImage: iconImage)
                            .resizable().scaledToFit()
                            .frame(width: 56, height: 56)
                            .cornerRadius(12)
                    } else {
                        Image(systemName: "app.gift.fill")
                            .font(.system(size: 40)).foregroundColor(.blue)
                            .frame(width: 56, height: 56)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(summary.displayName).font(.headline)
                        Text(summary.bundleID).font(.caption).foregroundColor(.secondary)
                    }
                }
                row("版本", "\(summary.version) (\(summary.build))")
                row("最低系统", summary.minOS.isEmpty ? "—" : summary.minOS)
                row("App 体积", appSizeText)
                row("可执行文件", summary.executableName)
            }

            if let machInfo {
                Section(header: Text("主二进制")) {
                    row("架构", machInfo.isFat ? "Fat：\(machInfo.fatArches.map(\.cputype).joined(separator: " / "))" : machInfo.cputypeText)
                    row("最低系统（LC）", machInfo.minOSVersion ?? "—")
                    row("代码签名", machInfo.hasCodeSignature ? "有" : "无")
                    row("加密", machInfo.cryptidText)
                        .foregroundColor(machInfo.cryptid > 0 ? .orange : .primary)
                    if let ldid = IpaService.findLdid() {
                        row("重签工具", "检测到 ldid（\(ldid.path)）")
                    } else {
                        row("重签工具", "未检测到 ldid（越狱环境可用）").foregroundColor(.secondary)
                    }
                }
            }

            if let entitlementsText {
                Section(header: Text("Entitlements")) {
                    ScrollView {
                        Text(entitlementsText)
                            .font(.system(size: 11, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 200)
                }
            }

            Section(header: Text("操作")) {
                Button {
                    showOpenBrowser = true
                } label: {
                    Label("在文件管理器中打开（可改 Info.plist / 换资源）", systemImage: "folder")
                }
                NavigationLink {
                    let exeURL = IpaService.executableURL(appDir: appDir, summary: summary)
                    if FileManager.default.fileExists(atPath: exeURL.path) {
                        MachOViewerScreen(item: FileItem(
                            url: exeURL, isDirectory: false, size: 0,
                            modificationDate: nil, permissions: 0, owner: "", group: ""))
                    }
                } label: {
                    Label("Mach-O 查看器（主二进制）", systemImage: "memorychip")
                }
                Button {
                    repack(appDir: appDir)
                } label: {
                    if repacking {
                        HStack { ProgressView(); Text("打包中…") }
                    } else {
                        Label("重打包为 IPA", systemImage: "arrow.up.doc")
                    }
                }
                .disabled(repacking)
                Text("修改解包目录里的文件后，点「重打包」生成新 ipa（未重签；侧载/TrollStore 安装时按需处理签名）")
                    .font(.caption).foregroundColor(.secondary)

                // Darksword 砸壳：仅对 FairPlay 加密的包提供，需设备已安装同 bundleID 应用
                if let machInfo, machInfo.cryptid > 0 {
                    Divider()
                    if dumpRunning {
                        VStack(alignment: .leading, spacing: 6) {
                            ProgressView(value: dumpProgress)
                            Text("砸壳中：会拉起目标 App 并从内存转储解密，请保持前台…")
                                .font(.caption).foregroundColor(.secondary)
                        }
                    } else if appState.privilege != .sandbox && DarkswordDump.isReady {
                        Button {
                            dumpIPA()
                        } label: {
                            Label("砸壳重打包（Darksword）", systemImage: "lock.open")
                        }
                        Text("生成 <原名>_decrypted.ipa（不覆盖原文件）；需要设备已安装该应用")
                            .font(.caption).foregroundColor(.secondary)
                    } else {
                        Label("砸壳需要先完成 Darksword 提权（本次会话）", systemImage: "lock")
                            .font(.caption).foregroundColor(.secondary)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    @State private var dumpRunning = false
    @State private var dumpProgress = 0.0

    private func dumpIPA() {
        dumpRunning = true
        dumpProgress = 0
        let dir = item.url.deletingLastPathComponent()
        Task.detached(priority: .userInitiated) {
            do {
                let out = try DarkswordDump.dumpIPADownload(
                    ipaURL: item.url,
                    into: dir,
                    onLog: { _ in },
                    onProgress: { p in
                        DispatchQueue.main.async { dumpProgress = p }
                    }
                )
                await MainActor.run {
                    dumpRunning = false
                    repackResult = "砸壳完成：\(out.lastPathComponent)（与原 ipa 同目录）"
                    showRepackDone = true
                }
            } catch {
                await MainActor.run {
                    dumpRunning = false
                    repackResult = "砸壳失败：\(error.localizedDescription)"
                    showRepackDone = true
                }
            }
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(label).foregroundColor(.secondary)
            Spacer()
            Text(value)
                .font(.system(.footnote, design: .monospaced))
                .lineLimit(3)
                .multilineTextAlignment(.trailing)
        }
    }

    // MARK: - 加载 / 操作

    private func load() {
        let ipaURL = item.url
        let workDir = ipaURL.deletingLastPathComponent()
        Task.detached(priority: .userInitiated) {
            do {
                let appDir = try IpaService.unpack(ipaURL, into: workDir)
                let summary = IpaService.summary(appDir: appDir)
                var info: MachOInfo?
                var ents: String?
                if let summary {
                    let exe = IpaService.executableURL(appDir: appDir, summary: summary)
                    if MachOParser.looksLikeMachO(exe), let mi = try? MachOParser.parse(exe) {
                        info = mi
                        if let xml = mi.entitlementsXML {
                            ents = String(data: xml, encoding: .utf8)
                        }
                    }
                }
                let size = FileOperations.directorySize(appDir)
                let sizeText = ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
                let iconURL = IpaService.iconURL(appDir: appDir, summary: summary)
                let icon = iconURL.flatMap { UIImage(contentsOfFile: $0.path) }
                await MainActor.run {
                    self.appDir = appDir
                    self.summary = summary
                    self.machInfo = info
                    self.entitlementsText = ents
                    self.appSizeText = sizeText
                    self.iconImage = icon
                }
            } catch {
                await MainActor.run {
                    errorText = "解包失败：\(error.localizedDescription)"
                    failed = true
                }
            }
        }
    }

    private func repack(appDir: URL) {
        repacking = true
        let dir = item.url.deletingLastPathComponent()
        Task.detached(priority: .userInitiated) {
            do {
                let out = try IpaService.repack(appDir: appDir, into: dir)
                await MainActor.run {
                    repacking = false
                    repackResult = "已生成：\(out.lastPathComponent)（与原 ipa 同目录）"
                    showRepackDone = true
                }
            } catch {
                await MainActor.run {
                    repacking = false
                    repackResult = "失败：\(error.localizedDescription)"
                    showRepackDone = true
                }
            }
        }
    }
}
