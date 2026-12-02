import SwiftUI
import UniformTypeIdentifiers

// MARK: - 网盘账号存取

struct WebDAVAccount: Codable, Identifiable, Hashable {
    let name: String
    let server: String
    let user: String
    var id: String { server + "|" + user }
}

enum WebDAVAccountStore {
    static let key = "cloud.webdav.accounts"

    static func all() -> [WebDAVAccount] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let list = try? JSONDecoder().decode([WebDAVAccount].self, from: data) else {
            return []
        }
        return list
    }

    static func save(_ list: [WebDAVAccount]) {
        if let data = try? JSONEncoder().encode(list) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    static func password(for account: WebDAVAccount) -> String? {
        Keychain.get("webdav.pass|\(account.id)")
    }
}

// MARK: - 网盘首页

struct CloudHomeScreen: View {
    @State private var webdavs: [WebDAVAccount] = WebDAVAccountStore.all()
    @State private var showWebDAVAdd = false
    @State private var showOneDriveSetup = false
    @State private var showImporter = false
    @State private var message = ""
    @State private var showError = false
    @State private var importsURL: URL?
    @State private var providers: [FSProviderStore.Entry] = FSProviderStore.all()
    @State private var showFolderPicker = false
    @State private var showFileLinkPicker = false
    @State private var ftps: [FTPAccount] = FTPAccountStore.all()
    @State private var showFTPAdd = false

    private var oneDrive: OneDriveStore { OneDriveStore.shared }
    private var oneDriveReady: Bool { oneDrive.isConfigured }

    private var importsDir: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Imports")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    var body: some View {
        List {
            Section(header: Text("「文件」App 位置（零配置直连）"),
                    footer: Text("系统「文件」App 里登录过 OneDrive / iCloud 云盘 / Google Drive，这里就能直接挂载浏览与编辑，改动会由系统自动同步回网盘，无需任何账号配置。")) {
                ForEach(providers) { entry in
                    NavigationLink {
                        FSProviderBrowserScreen(entry: entry)
                    } label: {
                        HStack {
                            Image(systemName: "externaldrive.connected.to.line.below.fill")
                                .foregroundColor(Theme.folder)
                            Text(entry.name).lineLimit(1)
                        }
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            var list = providers
                            list.removeAll { $0.id == entry.id }
                            FSProviderStore.save(list)
                            providers = list
                        } label: {
                            Label("移除", systemImage: "trash")
                        }
                    }
                }
                Button {
                    showFolderPicker = true
                } label: {
                    Label("浏览并添加位置", systemImage: "plus.viewfinder")
                }
            }

            Section(header: Text("网盘位置")) {
                HStack {
                    Image(systemName: "cloud.fill").foregroundColor(Theme.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("OneDrive")
                        Text(oneDriveReady ? "已连接" : "未连接")
                            .font(.caption).foregroundColor(.secondary)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    if oneDriveReady { /* NavigationLink 无法条件化，用 destination 包装 */ }
                    else { showOneDriveSetup = true }
                }
                .background {
                    if oneDriveReady {
                        NavigationLink(destination: CloudBrowserScreen(store: oneDrive, dir: "")) {
                            EmptyView()
                        }.opacity(0)
                    }
                }

                ForEach(webdavs) { account in
                    NavigationLink {
                        CloudBrowserScreen(
                            store: WebDAVStore(server: account.server, user: account.user,
                                               pass: WebDAVAccountStore.password(for: account) ?? ""),
                            dir: "")
                    } label: {
                        HStack {
                            Image(systemName: "externaldrive.fill").foregroundColor(Theme.archive)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(account.name.isEmpty ? URL(string: account.server)?.host ?? account.server : account.name)
                                Text(account.user).font(.caption).foregroundColor(.secondary)
                            }
                        }
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            var list = webdavs
                            list.removeAll { $0.id == account.id }
                            WebDAVAccountStore.save(list)
                            webdavs = list
                            Keychain.delete("webdav.pass|\(account.id)")
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }

                ForEach(ftps) { account in
                    NavigationLink {
                        CloudBrowserScreen(
                            store: FTPStore(host: account.host,
                                            port: UInt16(account.port) ?? 21,
                                            user: account.user,
                                            pass: FTPAccountStore.password(for: account) ?? ""),
                            dir: "")
                    } label: {
                        HStack {
                            Image(systemName: "network").foregroundColor(Theme.code)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(account.name.isEmpty ? account.host : account.name)
                                Text("\(account.user)@\(account.host):\(account.port)").font(.caption).foregroundColor(.secondary)
                            }
                        }
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            var list = ftps
                            list.removeAll { $0.id == account.id }
                            FTPAccountStore.save(list)
                            ftps = list
                            Keychain.delete("ftp.pass|\(account.id)")
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }
            }

            Section(header: Text("从「文件」App 导入"),
                    footer: Text("凡在系统「文件」App 里挂载的位置——OneDrive、iCloud 云盘、Google Drive 等——都可以通过这里直接导入文件或整个文件夹。")) {
                Button {
                    showImporter = true
                } label: {
                    Label("选择文件或文件夹导入（拷贝）", systemImage: "square.and.arrow.down.on.square")
                }
                Button {
                    showFileLinkPicker = true
                } label: {
                    Label("原地链接文件（不复制，直接编辑原文件）", systemImage: "link")
                }
                Button {
                    importsURL = importsDir
                } label: {
                    Label("打开导入目录", systemImage: "tray.full")
                }
                .background(
                    NavigationLink(destination: importsDestination, isActive: Binding(
                        get: { importsURL != nil },
                        set: { if !$0 { importsURL = nil } })) { EmptyView() }.hidden()
                )
            }

            Section(header: Text("添加")) {
                Button {
                    showWebDAVAdd = true
                } label: {
                    Label("添加 WebDAV（坚果云 / Nextcloud / 群晖…）", systemImage: "externaldrive.badge.plus")
                }
                Button {
                    showFTPAdd = true
                } label: {
                    Label("添加 FTP 服务器", systemImage: "network")
                }
                Button {
                    showOneDriveSetup = true
                } label: {
                    Label(oneDriveReady ? "重新连接 OneDrive" : "连接 OneDrive",
                          systemImage: "link.badge.plus")
                }
            }
        }
        .navigationTitle("网盘")
        .sheet(isPresented: $showWebDAVAdd) {
            WebDAVAddSheet { account in
                var list = webdavs
                list.append(account)
                WebDAVAccountStore.save(list)
                webdavs = list
            }
        }
        .sheet(isPresented: $showFTPAdd) {
            FTPAddSheet { account in
                var list = ftps
                list.append(account)
                FTPAccountStore.save(list)
                ftps = list
            }
        }
        .sheet(isPresented: $showOneDriveSetup) {
            OneDriveSetupSheet { message in
                self.message = message
                showError = true
            }
        }
        .sheet(isPresented: $showFolderPicker) {
            FolderPickerView(onPick: { url in
                _ = url.startAccessingSecurityScopedResource()
                if let data = try? url.bookmarkData() {
                    var list = providers
                    if !list.contains(where: { $0.name == url.lastPathComponent }) {
                        list.append(FSProviderStore.Entry(name: url.lastPathComponent, bookmark: data))
                        FSProviderStore.save(list)
                        providers = list
                        message = "已添加位置：\(url.lastPathComponent)（点击列表项进入）"
                        showError = true
                    }
                }
            }, onCancel: {})
        }
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: [.data, .folder],
                      allowsMultipleSelection: true) { result in
            handleImport(result)
        }
        .fileImporter(isPresented: $showFileLinkPicker,
                      allowedContentTypes: [.data],
                      allowsMultipleSelection: false) { result in
            handleLink(result)
        }
        .alert("提示", isPresented: $showError) {
            Button("好", role: .cancel) {}
        } message: {
            Text(message)
        }
    }

    @ViewBuilder
    private var importsDestination: some View {
        if let importsURL {
            FileListView(startAt: importsURL)
        }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let e):
            message = "选择失败：\(e.localizedDescription)"
            showError = true
        case .success(let urls):
            var ok = 0
            for url in urls {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let dest = importsDir.appendingPathComponent(url.lastPathComponent)
                do {
                    if FileManager.default.fileExists(atPath: dest.path) {
                        try FileManager.default.removeItem(at: dest)
                    }
                    try FileManager.default.copyItem(at: url, to: dest)
                    ok += 1
                } catch {
                    message = "导入失败：\(error.localizedDescription)"
                    showError = true
                }
            }
            if ok > 0 {
                message = "已导入 \(ok) 项到 Imports/"
                showError = true
            }
        }
    }

    /// 原地链接：不复制，bookmark 持久化，打开即编辑原文件
    private func handleLink(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let e):
            message = "选择失败：\(e.localizedDescription)"
            showError = true
        case .success(let urls):
            guard let url = urls.first else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? url.bookmarkData() else {
                message = "无法为该位置创建持久链接"
                showError = true
                return
            }
            var list = providers
            let name = url.lastPathComponent
            if !list.contains(where: { $0.name == name }) {
                list.append(FSProviderStore.Entry(name: name, bookmark: data))
                FSProviderStore.save(list)
                providers = list
            }
            message = "已链接：\(name)（在「文件」App 位置列表中点击打开）"
            showError = true
        }
    }
}

// MARK: - WebDAV 添加

struct WebDAVAddSheet: View {
    var onAdd: (WebDAVAccount) -> Void
    @Environment(\.presentationMode) private var presentationMode

    @State private var name = ""
    @State private var server = ""
    @State private var user = ""
    @State private var pass = ""

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("WebDAV 服务器"),
                        footer: Text("示例：https://dav.jianguoyun.com/dav/ 。密码用应用专用密码（如坚果云）。")) {
                    TextField("备注名（可选）", text: $name)
                    TextField("服务器地址 https://…", text: $server)
                        .keyboardType(.URL)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                    TextField("用户名", text: $user)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                    SecureField("密码", text: $pass)
                }
            }
            .navigationTitle("添加 WebDAV")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { presentationMode.wrappedValue.dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .disabled(server.isEmpty || user.isEmpty)
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func save() {
        var s = server.trimmingCharacters(in: .whitespaces)
        if !s.hasPrefix("http") { s = "https://" + s }
        let account = WebDAVAccount(name: name.trimmingCharacters(in: .whitespaces),
                                    server: s,
                                    user: user.trimmingCharacters(in: .whitespaces))
        Keychain.set(pass, forKey: "webdav.pass|\(account.id)")
        onAdd(account)
        presentationMode.wrappedValue.dismiss()
    }
}

// MARK: - FTP 添加

struct FTPAddSheet: View {
    var onAdd: (FTPAccount) -> Void
    @Environment(\.presentationMode) private var presentationMode

    @State private var name = ""
    @State private var host = ""
    @State private var portText = "21"
    @State private var user = ""
    @State private var pass = ""

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("FTP 服务器"),
                        footer: Text("被动模式，明文传输（FTPS 暂不支持）。建议仅用于局域网或可信网络。")) {
                    TextField("备注名（可选）", text: $name)
                    TextField("主机，如 192.168.1.10", text: $host)
                        .keyboardType(.URL)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                    TextField("端口", text: $portText)
                        .keyboardType(.numberPad)
                    TextField("用户名", text: $user)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                    SecureField("密码", text: $pass)
                }
            }
            .navigationTitle("添加 FTP")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { presentationMode.wrappedValue.dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .disabled(host.isEmpty || user.isEmpty)
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func save() {
        let account = FTPAccount(
            name: name.trimmingCharacters(in: .whitespaces),
            host: host.trimmingCharacters(in: .whitespaces),
            port: Int(portText) ?? 21,
            user: user.trimmingCharacters(in: .whitespaces))
        Keychain.set(pass, forKey: "ftp.pass|\(account.id)")
        onAdd(account)
        presentationMode.wrappedValue.dismiss()
    }
}

// MARK: - OneDrive 配置 / 登录

struct OneDriveSetupSheet: View {
    var onDone: (String) -> Void
    @Environment(\.presentationMode) private var presentationMode

    @State private var clientID = UserDefaults.standard.string(forKey: "cloud.onedrive.client_id") ?? ""
    @State private var busy = false

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("Azure 应用 client_id"),
                        footer: Text("需要自己的 Microsoft 应用 ID：portal.azure.com → Microsoft Entra ID → 应用注册 → 新注册（账户类型选「任何组织目录中的账户和个人 Microsoft 账户」）→ 平台添加「移动应用程序」，重定向 URI 填 filemaster://auth → 复制「应用程序(客户端) ID」填到此处。仅存于本机。")) {
                    TextField("应用程序(客户端) ID", text: $clientID)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                        .font(.system(.footnote, design: .monospaced))
                }
                Section {
                    if busy {
                        HStack { ProgressView(); Text("等待 Microsoft 登录…") }
                    } else {
                        Button {
                            connect()
                        } label: {
                            Label("保存并登录 Microsoft 账户", systemImage: "person.badge.key")
                        }
                        .disabled(clientID.isEmpty)
                        if OneDriveStore.shared.isConfigured {
                            Button(role: .destructive) {
                                OneDriveStore.shared.logout()
                            } label: {
                                Label("退出登录（清除本机 token）", systemImage: "person.crop.circle.badge.xmark")
                            }
                        }
                    }
                }
            }
            .navigationTitle("OneDrive")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { presentationMode.wrappedValue.dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func connect() {
        let trimmed = clientID.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        UserDefaults.standard.set(trimmed, forKey: "cloud.onedrive.client_id")
        busy = true
        Task { @MainActor in
            let ok = await OneDriveStore.shared.login()
            busy = false
            onDone(ok ? "OneDrive 连接成功" : "登录未完成或配置有误（检查 client_id 与重定向 URI）")
            if ok { presentationMode.wrappedValue.dismiss() }
        }
    }
}

// MARK: - 网盘浏览器

struct CloudBrowserScreen: View {
    let store: CloudStore
    @State var dir: String

    @State private var items: [CloudItem] = []
    @State private var loading = true
    @State private var crumbs: [CloudItem] = []
    @State private var target: CloudItem?
    @State private var showUploader = false
    @State private var message = ""
    @State private var showError = false
    @State private var busyName: String?

    var body: some View {
        Group {
            if loading {
                ProgressView()
            } else if items.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "cloud").font(.system(size: 40)).foregroundColor(.secondary)
                    Text("空目录").foregroundColor(.secondary)
                }
            } else {
                List(items) { item in
                    Button {
                        if item.isDir { navigate(item) } else { target = item }
                    } label: {
                        HStack(spacing: 12) {
                            FileTileIcon(item: FileItem(url: URL(fileURLWithPath: item.name),
                                                        isDirectory: item.isDir, size: item.size,
                                                        modificationDate: nil, permissions: 0,
                                                        owner: "", group: ""))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name).foregroundColor(.primary).lineLimit(1)
                                Text(item.isDir ? "文件夹" : ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file))
                                    .font(.caption).foregroundColor(.secondary)
                            }
                            Spacer()
                            if busyName == item.name { ProgressView() }
                        }
                    }
                    .buttonStyle(.plain)
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle(store.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                if !crumbs.isEmpty {
                    Button {
                        goUp()
                    } label: {
                        Image(systemName: "chevron.up")
                    }
                }
            }
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button {
                    showUploader = true
                } label: {
                    Image(systemName: "square.and.arrow.up.on.square")
                }
                Button {
                    load()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
            }
        }
        .sheet(item: $target) { item in
            cloudItemSheet(item)
        }
        .fileImporter(isPresented: $showUploader,
                      allowedContentTypes: [.data],
                      allowsMultipleSelection: false) { result in
            handleUpload(result)
        }
        .alert("提示", isPresented: $showError) {
            Button("好", role: .cancel) {}
        } message: {
            Text(message)
        }
        .onAppear { load() }
    }

    @ViewBuilder
    private func cloudItemSheet(_ item: CloudItem) -> some View {
        NavigationView {
            Form {
                Section("文件") {
                    row("名称", item.name)
                    row("大小", ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file))
                }
                Section {
                    Button {
                        download(item)
                    } label: {
                        Label("下载到本机（CloudDownloads）", systemImage: "arrow.down.circle")
                    }
                    .disabled(busyName != nil)
                }
            }
            .navigationTitle(item.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { target = nil }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundColor(.secondary)
            Spacer()
            Text(value).font(.footnote).lineLimit(3).multilineTextAlignment(.trailing)
        }
    }

    private func navigate(_ item: CloudItem) {
        crumbs.append(CloudItem(id: dir, name: "…", isDir: true, size: 0))
        dir = item.id
        load()
    }

    private func goUp() {
        guard let last = crumbs.popLast() else { return }
        dir = last.id
        load()
    }

    private func load() {
        loading = items.isEmpty
        Task {
            do {
                let list = try await store.list(dir: dir)
                await MainActor.run {
                    items = list
                    loading = false
                }
            } catch {
                await MainActor.run {
                    loading = false
                    message = "加载失败：\(error.localizedDescription)"
                    showError = true
                }
            }
        }
    }

    private var downloadDir: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CloudDownloads")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func download(_ item: CloudItem) {
        busyName = item.name
        let dest = downloadDir.appendingPathComponent(item.name)
        Task {
            do {
                try await store.download(item, to: dest)
                await MainActor.run {
                    busyName = nil
                    target = nil
                    message = "已下载：\(dest.lastPathComponent)"
                    showError = true
                }
            } catch {
                await MainActor.run {
                    busyName = nil
                    message = "下载失败：\(error.localizedDescription)"
                    showError = true
                }
            }
        }
    }

    private func handleUpload(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let e):
            message = "选择失败：\(e.localizedDescription)"
            showError = true
        case .success(let urls):
            guard let url = urls.first else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            busyName = url.lastPathComponent
            Task {
                do {
                    try await store.upload(local: url, toDir: dir, as: url.lastPathComponent)
                    await MainActor.run {
                        busyName = nil
                        message = "已上传：\(url.lastPathComponent)"
                        showError = true
                        load()
                    }
                } catch {
                    await MainActor.run {
                        busyName = nil
                        message = "上传失败：\(error.localizedDescription)"
                        showError = true
                    }
                }
            }
        }
    }
}
