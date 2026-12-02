import SwiftUI

/// 文件属性 + 权限编辑（chmod / root 时 chown）。
struct FileInfoSheet: View {
    @Environment(\.presentationMode) private var presentationMode
    @EnvironmentObject var appState: AppState

    let item: FileItem

    @State private var octal = ""
    @State private var uidText = ""
    @State private var gidText = ""
    @State private var dirSizeText = ""
    @State private var applied = false
    @State private var errorText = ""
    @State private var showError = false
    @State private var hashes: (md5: String, sha1: String, sha256: String)?
    @State private var computingHash = false
    @State private var modDate = Date()

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("基本信息")) {
                    row("路径", item.path)
                    row("类型", item.isDirectory ? "目录" : "文件")
                    if item.isDirectory {
                        row("目录大小", dirSizeText.isEmpty ? "计算中…" : dirSizeText)
                    } else {
                        row("大小", item.sizeText)
                    }
                    row("修改时间", item.dateText)
                    row("所有者", "\(item.owner) : \(item.group)")
                    row("权限", "\(item.permissionsText)（\(item.octalText)）")
                }

                Section(header: Text("修改权限（chmod）")) {
                    TextField(item.octalText, text: $octal)
                        .keyboardType(.numberPad)
                        .autocapitalization(.none)
                    Button("应用") { applyChmod() }
                }

                if appState.privilege == .root {
                    Section(header: Text("修改所有者（chown，需要 root）")) {
                        TextField("uid（数字）", text: $uidText)
                            .keyboardType(.numberPad)
                        TextField("gid（数字）", text: $gidText)
                            .keyboardType(.numberPad)
                        Button("应用") { applyChown() }
                    }
                }

                Section {
                    Button(appState.isBookmarked(item.url) ? "从收藏移除" : "加入收藏") {
                        appState.toggleBookmark(item.url)
                    }
                }

                Section(header: Text("修改时间（touch）")) {
                    DatePicker("修改时间", selection: $modDate, displayedComponents: [.date, .hourAndMinute])
                    Button("应用") { applyModDate() }
                }

                Section(header: Text("校验（≤256MB）")) {
                    if let hashes {
                        Text(hashes.md5).font(.system(size: 10, design: .monospaced)).textSelection(.enabled)
                        Text("SHA-1: " + hashes.sha1).font(.system(size: 10, design: .monospaced)).textSelection(.enabled)
                        Text("SHA-256: " + hashes.sha256).font(.system(size: 10, design: .monospaced)).textSelection(.enabled)
                    } else if computingHash {
                        HStack { ProgressView(); Text("计算中…").font(.footnote).foregroundColor(.secondary) }
                    } else if !item.isDirectory {
                        Button("计算 MD5 / SHA") { computeHashes() }
                    }
                }

                if applied {
                    Section { Text("✓ 已应用").foregroundColor(.green) }
                }
            }
            .navigationTitle("属性")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { presentationMode.wrappedValue.dismiss() }
                }
            }
            .alert("失败", isPresented: $showError) {
                Button("好", role: .cancel) {}
            } message: {
                Text(errorText)
            }
            .onAppear {
                octal = item.octalText
                if item.isDirectory {
                    let target = item.url
                    Task.detached(priority: .utility) {
                        let s = FileOperations.directorySize(target)
                        let text = ByteCountFormatter.string(fromByteCount: s, countStyle: .file)
                        await MainActor.run { dirSizeText = text }
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(label).foregroundColor(.secondary)
            Spacer()
            Text(value)
                .font(.footnote)
                .lineLimit(4)
                .multilineTextAlignment(.trailing)
        }
    }

    private func applyChmod() {
        let mode = octal.trimmingCharacters(in: .whitespaces)
        do {
            try FileOperations.setPermissions(item.url, modeOctal: mode)
            applied = true
        } catch {
            errorText = error.localizedDescription
            showError = true
        }
    }

    private func applyModDate() {
        do {
            try FileOperations.setModDate(item.url, date: modDate)
            applied = true
        } catch {
            errorText = error.localizedDescription
            showError = true
        }
    }

    private func computeHashes() {
        computingHash = true
        let url = item.url
        Task.detached(priority: .userInitiated) {
            let h = try? ChecksumService.hashes(for: url)
            await MainActor.run {
                computingHash = false
                if let h {
                    hashes = h
                } else {
                    errorText = "校验失败（文件过大或不可读）"
                    showError = true
                }
            }
        }
    }

    private func applyChown() {
        guard let uid = Int(uidText), let gid = Int(gidText) else { return }
        do {
            try FileOperations.setOwner(item.url, uid: uid, gid: gid)
            applied = true
        } catch {
            errorText = error.localizedDescription
            showError = true
        }
    }
}
