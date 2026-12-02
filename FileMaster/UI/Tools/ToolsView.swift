import SwiftUI

// MARK: - 工具页入口

struct ToolsView: View {
    var body: some View {
        List {
            Section(header: Text("应用")) {
                NavigationLink {
                    AppsScreen()
                } label: {
                    Label("应用管理", systemImage: "square.grid.3x3.fill")
                }
                NavigationLink {
                    TrashScreen()
                } label: {
                    Label("回收站", systemImage: "trash")
                }
            }
            Section(header: Text("网络")) {
                NavigationLink {
                    CloudHomeScreen()
                } label: {
                    Label("网盘（OneDrive / WebDAV）", systemImage: "cloud.fill")
                }
                NavigationLink {
                    ShareScreen()
                } label: {
                    Label("局域网共享（HTTP）", systemImage: "wifi")
                }
            }
            Section(header: Text("高级")) {
                NavigationLink {
                    TerminalScreen()
                } label: {
                    Label("命令执行器", systemImage: "terminal")
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("工具")
    }
}

// MARK: - 应用管理

struct AppsScreen: View {
    @EnvironmentObject var appState: AppState
    @State private var apps: [InstalledApp] = []
    @State private var loading = true
    @State private var detail: InstalledApp?
    @State private var message = ""
    @State private var showMessage = false
    @State private var busy = false

    var body: some View {
        Group {
            if !AppManager.isAvailable() {
                VStack(spacing: 12) {
                    Image(systemName: "lock.shield").font(.largeTitle).foregroundColor(.secondary)
                    Text("需要 TrollStore 或越狱环境\n才能列出已安装应用")
                        .multilineTextAlignment(.center)
                        .foregroundColor(.secondary)
                }
            } else if loading {
                ProgressView("扫描中…")
            } else {
                List(apps) { app in
                    Button {
                        detail = app
                    } label: {
                        HStack {
                            Image(systemName: app.isSystem ? "gearshape.2" : "app.fill")
                                .foregroundColor(app.isSystem ? .gray : .blue)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(app.displayName).foregroundColor(.primary)
                                Text("\(app.bundleID) · \(app.version)")
                                    .font(.caption).foregroundColor(.secondary).lineLimit(1)
                            }
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle("应用管理")
        .sheet(item: $detail) { app in
            AppDetailScreen(app: app) { msg in
                message = msg
                showMessage = true
            }
            .environmentObject(appState)
        }
        .alert("提示", isPresented: $showMessage) {
            Button("好", role: .cancel) {}
        } message: {
            Text(message)
        }
        .onAppear {
            guard apps.isEmpty else { return }
            Task.detached(priority: .userInitiated) {
                let list = AppManager.scan()
                await MainActor.run {
                    apps = list
                    loading = false
                }
            }
        }
    }
}

struct AppDetailScreen: View {
    let app: InstalledApp
    let onMessage: (String) -> Void
    @Environment(\.presentationMode) private var presentationMode
    @EnvironmentObject var appState: AppState
    @State private var showBrowser = false
    @State private var showDataBrowser = false
    @State private var encryptedMark: String = "…"
    @State private var dumping = false
    @State private var dumpProgress = 0.0
    @State private var dumpLog = ""

    private var dumpAvailable: Bool {
        appState.privilege != .sandbox && DarkswordDump.isReady
    }

    var body: some View {
        NavigationView {
            Form {
                Section("信息") {
                    row("名称", app.displayName)
                    row("Bundle ID", app.bundleID)
                    row("版本", app.version)
                    row("类型", app.isSystem ? "系统应用" : "用户应用")
                    row("加密", encryptedMark)
                    row("路径", app.name)
                }
                Section("操作") {
                    if dumping {
                        VStack(alignment: .leading, spacing: 6) {
                            ProgressView(value: dumpProgress)
                            Text(dumpLog.components(separatedBy: "\n").last ?? "")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                        .padding(.vertical, 2)
                    } else {
                        Button {
                            extract()
                        } label: {
                            Label(
                                dumpAvailable ? "提取为 IPA（加密自动砸壳）" : "提取为 IPA",
                                systemImage: "arrow.down.doc"
                            )
                        }
                    }
                    NavigationLink(isActive: $showBrowser) {
                        FileListView(startAt: app.bundleURL)
                    } label: {
                        Label("在文件管理器中打开", systemImage: "folder")
                    }
                    if appState.privilege != .sandbox {
                        Button {
                            showDataBrowser = true
                        } label: {
                            Label("打开数据容器", systemImage: "shippingbox")
                        }
                        Text("数据容器查找需扫描全盘，可能耗时数秒").font(.caption).foregroundColor(.secondary)
                    }
                    if dumpAvailable && encryptedMark == "FairPlay 加密" {
                        Text("砸壳会自动拉起目标 App 并在数秒后从内存转储解密，期间请保持前台。")
                            .font(.caption).foregroundColor(.secondary)
                    }
                }
            }
            .navigationTitle(app.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { presentationMode.wrappedValue.dismiss() }
                }
            }
            .sheet(isPresented: $showDataBrowser) {
                NavigationView {
                    DataContainerPicker(app: app)
                }
                .environmentObject(appState)
            }
            .onAppear {
                Task.detached(priority: .utility) {
                    let mark: String
                    if let enc = DarkswordDump.encryptedStatus(app: app) {
                        mark = enc ? "FairPlay 加密" : "未加密"
                    } else {
                        mark = "未知"
                    }
                    await MainActor.run { encryptedMark = mark }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(label).foregroundColor(.secondary)
            Spacer()
            Text(value).font(.footnote).lineLimit(4).multilineTextAlignment(.trailing)
        }
    }

    private func extract() {
        let elevated = appState.privilege != .sandbox
        let dir = URL(fileURLWithPath: elevated ? "/var/mobile/Documents" : FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.path ?? NSTemporaryDirectory())
            .appendingPathComponent("ExtractedIPA")

        // 无沙盒 + 内核原语可用 + FairPlay 加密 → 砸壳提取；否则普通打包
        if elevated, dumpAvailable, encryptedMark == "FairPlay 加密" {
            dumping = true
            dumpProgress = 0
            dumpLog = ""
            Task.detached(priority: .userInitiated) {
                do {
                    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    let out = try DarkswordDump.extractDecryptedIPA(
                        app: app,
                        into: dir,
                        onLog: { line in
                            DispatchQueue.main.async {
                                dumpLog += line + "\n"
                                if dumpLog.count > 20_000 { dumpLog = String(dumpLog.suffix(10_000)) }
                            }
                        },
                        onProgress: { p in
                            DispatchQueue.main.async { dumpProgress = p }
                        }
                    )
                    await finish("已解密提取：\(out.lastPathComponent)\n（\(dir.path)/）")
                } catch {
                    await finish("砸壳失败：\(error.localizedDescription)")
                }
            }
        } else {
            Task.detached(priority: .userInitiated) {
                do {
                    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    let out = try AppManager.extractIPA(app, into: dir)
                    await finish("已提取：\(out.lastPathComponent)\n（\(dir.path)/）")
                } catch {
                    await finish("提取失败：\(error.localizedDescription)")
                }
            }
        }
    }

    private func finish(_ msg: String) async {
        await MainActor.run {
            dumping = false
            onMessage(msg)
        }
    }
}

// MARK: - 数据容器选择（root）

struct DataContainerPicker: View {
    let app: InstalledApp
    @Environment(\.presentationMode) private var presentationMode
    @State private var scanning = true
    @State private var container: URL?

    var body: some View {
        Group {
            if scanning {
                ProgressView("扫描数据容器中…（全盘遍历，可能数秒）")
            } else if let container {
                List {
                    Section {
                        Text(container.path)
                            .font(.caption)
                            .textSelection(.enabled)
                    }
                    Section {
                        NavigationLink {
                            FileListView(startAt: container)
                        } label: {
                            Label("浏览容器目录", systemImage: "folder")
                        }
                        NavigationLink {
                            FileListView(startAt: container.appendingPathComponent("Documents"))
                        } label: {
                            Label("Documents", systemImage: "doc")
                        }
                        NavigationLink {
                            FileListView(startAt: container.appendingPathComponent("Library"))
                        } label: {
                            Label("Library", systemImage: "books.vertical")
                        }
                    }
                }
                .listStyle(.insetGrouped)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "shippingbox").font(.largeTitle).foregroundColor(.secondary)
                    Text("未找到该应用的数据容器").foregroundColor(.secondary)
                }
            }
        }
        .navigationTitle("数据容器")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("关闭") { presentationMode.wrappedValue.dismiss() }
            }
        }
        .onAppear {
            Task.detached(priority: .userInitiated) {
                let c = AppManager.dataContainer(for: app.bundleID)
                await MainActor.run {
                    container = c
                    scanning = false
                }
            }
        }
    }
}

// MARK: - 局域网共享

struct ShareScreen: View {
    @EnvironmentObject var appState: AppState
    @State private var path = ""
    @State private var portText = "8391"
    @State private var running = false
    @State private var logs: [String] = []

    var body: some View {
        Form {
            Section(header: Text("共享目录"), footer: Text("电脑/手机浏览器打开显示的地址即可浏览、下载，或在页面里上传文件。")) {
                TextField("目录路径", text: $path)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
                    .font(.system(.footnote, design: .monospaced))
                HStack {
                    Text("端口")
                    TextField("8391", text: $portText)
                        .keyboardType(.numberPad)
                }
                if running {
                    Button(role: .destructive) {
                        LANFileServer.shared.stop()
                        running = false
                        logLine("已停止")
                    } label: {
                        Label("停止共享", systemImage: "stop.circle")
                    }
                } else {
                    Button {
                        startShare()
                    } label: {
                        Label("开始共享", systemImage: "play.circle")
                    }
                }
            }
            if running {
                Section(header: Text("访问地址")) {
                    if let ip = LANFileServer.localIP() {
                        Text("http://\(ip):\(portText)")
                            .font(.system(.body, design: .monospaced))
                            .textSelection(.enabled)
                    }
                }
            }
            Section(header: Text("日志")) {
                if logs.isEmpty {
                    Text("暂无").foregroundColor(.secondary).font(.footnote)
                }
                ForEach(Array(logs.enumerated().reversed()), id: \.offset) { _, line in
                    Text(line).font(.system(.caption2, design: .monospaced))
                }
            }
        }
        .navigationTitle("局域网共享")
        .onAppear {
            LANFileServer.shared.onLog = { line in self.logLine(line) }
            if path.isEmpty {
                path = appState.privilege == .sandbox
                    ? (FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.path ?? "")
                    : "/var/mobile/Documents"
            }
        }
        .onDisappear {
            if running {
                LANFileServer.shared.stop()
                running = false
            }
        }
    }

    private func logLine(_ s: String) {
        logs.append("\(dateText()) \(s)")
        if logs.count > 50 { logs.removeFirst(logs.count - 50) }
    }

    private func dateText() -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f.string(from: Date())
    }

    private func startShare() {
        let dir = URL(fileURLWithPath: path)
        guard FileManager.default.isReadableFile(atPath: dir.path) else {
            logLine("目录不可读：\(path)")
            return
        }
        let port = UInt16(portText) ?? 8391
        if let err = LANFileServer.shared.start(root: dir, port: port) {
            logLine(err)
            running = false
        } else {
            running = true
            logLine("启动成功，根目录：\(path)")
        }
    }
}

// MARK: - 交互式终端（pty + sh）

struct TerminalScreen: View {
    @StateObject private var session = TerminalViewModel()
    @State private var input = ""
    @State private var output = ""
    @State private var started = false
    @State private var errorText = ""
    @State private var showError = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Circle().fill(session.running ? .green : .secondary).frame(width: 8, height: 8)
                Text(session.running ? "sh 会话运行中（ANSI 码按原文显示）" : "会话未运行")
                    .font(.caption).foregroundColor(.secondary)
                Spacer()
                if session.running {
                    Button("结束", role: .destructive) {
                        session.stop()
                        output += "\n[已手动结束]\n"
                    }
                    .font(.caption)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(Color(UIColor.tertiarySystemBackground))

            ScrollViewReader { proxy in
                ScrollView {
                    Text(output.isEmpty ? "（终端输出显示在这里）" : output)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundColor(output.isEmpty ? .secondary : .primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .textSelection(.enabled)
                        .id("bottom")
                }
                .background(Color(UIColor.secondarySystemBackground))
                .onChange(of: output, perform: { _ in
                    proxy.scrollTo("bottom", anchor: .bottom)
                })
            }

            HStack(spacing: 8) {
                TextField(session.running ? "输入命令…" : "先启动会话", text: $input)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
                    .font(.system(.footnote, design: .monospaced))
                    .onSubmit { submit() }
                if session.running {
                    Button("发送") { submit() }
                        .disabled(input.isEmpty)
                } else {
                    Button("启动 sh") { start() }
                }
            }
            .padding(8)
            .background(Color(UIColor.tertiarySystemBackground))
        }
        .navigationTitle("终端")
        .navigationBarTitleDisplayMode(.inline)
        .alert("提示", isPresented: $showError) {
            Button("好", role: .cancel) {}
        } message: {
            Text(errorText)
        }
        .onDisappear {
            session.stop()
        }
    }

    private func start() {
        guard !started else { return }
        started = true
        session.onAppend = { text in
            DispatchQueue.main.async {
                output += text
                if output.count > 200_000 {
                    output = String(output.suffix(100_000))
                }
            }
        }
        session.onTerminate = {
            DispatchQueue.main.async {
                output += "\n[会话已结束]\n"
            }
        }
        if let err = session.start() {
            errorText = err
            showError = true
            started = false
        }
    }

    private func submit() {
        let line = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return }
        session.writeLine(line)
        input = ""
    }
}

/// 终端会话视图模型（供 SwiftUI 持有）
final class TerminalViewModel: ObservableObject {
    private var pty: PTYSession?
    var onAppend: ((String) -> Void)?
    var onTerminate: (() -> Void)?

    var running: Bool { pty?.running == true }

    func start() -> String? {
        let p = PTYSession()
        pty = p
        p.onOutput = { [weak self] text in
            self?.onAppend?(text)
        }
        p.onExit = { [weak self] in
            self?.onTerminate?()
        }
        return p.start()
    }

    func writeLine(_ text: String) {
        pty?.writeLine(text)
    }

    func stop() {
        pty?.stop()
    }
}
