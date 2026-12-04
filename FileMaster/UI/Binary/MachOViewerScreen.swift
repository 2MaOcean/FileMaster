import SwiftUI

/// Mach-O 查看器（对应 MT 的 DEX 编辑器的查看层）
struct MachOViewerScreen: View {
    let item: FileItem
    @Environment(\.presentationMode) private var presentationMode

    @State private var info: MachOInfo?
    @State private var errorText = ""

    var body: some View {
        NavigationView {
            Group {
                if let info {
                    List {
                        Section(header: Text("概要")) {
                            row("架构", info.cputypeText)
                            row("类型", info.filetypeText)
                            row("Fat 二进制", info.isFat ? "是（\(info.fatArches.count) 个架构）" : "否")
                            if info.isFat {
                                ForEach(Array(info.fatArches.enumerated()), id: \.offset) { _, a in
                                    row("  架构", "\(a.cputype) @ 0x\(String(a.offset, radix: 16)) (\(a.size) B)")
                                }
                            }
                            if let uuid = info.uuid { row("UUID", uuid) }
                            if let os = info.minOSVersion { row("最低系统", os) }
                            row("代码签名", info.hasCodeSignature ? "有（LC_CODE_SIGNATURE）" : "无")
                            row("加密", info.cryptidText)
                                .foregroundColor(info.cryptid > 0 ? .orange : .primary)
                            row("动态库数", "\(info.dylibs.count)")
                        }

                        Section(header: Text("Segments / Sections")) {
                            ForEach(Array(info.segments.enumerated()), id: \.offset) { _, seg in
                                DisclosureGroup {
                                    ForEach(Array(seg.sections.enumerated()), id: \.offset) { _, s in
                                        row(s.name, String(format: "0x%llX · %lld B", s.addr, s.size))
                                    }
                                } label: {
                                    HStack {
                                        Image(systemName: "memorychip").foregroundColor(.teal)
                                        Text(seg.name).font(.system(.body, design: .monospaced))
                                        Spacer()
                                        Text(ByteCountFormatter.string(fromByteCount: Int64(seg.filesize), countStyle: .file))
                                            .font(.caption).foregroundColor(.secondary)
                                    }
                                }
                            }
                        }

                        if !info.dylibs.isEmpty {
                            Section(header: Text("链接的动态库")) {
                                ForEach(Array(info.dylibs.enumerated()), id: \.offset) { _, dy in
                                    Text((dy as NSString).lastPathComponent)
                                        .font(.system(.footnote, design: .monospaced))
                                        .lineLimit(1)
                                }
                            }
                        }

                        if !info.signatureSlots.isEmpty {
                            Section(header: Text("代码签名槽")) {
                                ForEach(Array(info.signatureSlots.enumerated()), id: \.offset) { _, slot in
                                    row(slot.name, "\(slot.size) B")
                                }
                            }
                        }

                        if !info.objcClassNames.isEmpty || !info.objcMethodNames.isEmpty {
                            Section(header: Text("ObjC 元数据")) {
                                DisclosureGroup("类名（\(info.objcClassNames.count)）") {
                                    ForEach(Array(info.objcClassNames.prefix(300).enumerated()), id: \.offset) { _, name in
                                        Text(name).font(.system(size: 11, design: .monospaced)).lineLimit(1)
                                    }
                                }
                                DisclosureGroup("方法名 / selector（\(info.objcMethodNames.count)）") {
                                    ForEach(Array(info.objcMethodNames.prefix(300).enumerated()), id: \.offset) { _, name in
                                        Text(name).font(.system(size: 11, design: .monospaced)).lineLimit(1)
                                    }
                                }
                            }
                        }

                        if let ent = info.entitlementsXML,
                           let xml = String(data: ent, encoding: .utf8) {
                            Section(header: Text("Entitlements（XML）")) {
                                ScrollView {
                                    Text(xml)
                                        .font(.system(size: 11, design: .monospaced))
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .frame(height: 240)
                            }
                        } else if info.hasCodeSignature {
                            Section(header: Text("Entitlements")) {
                                Text("签名 blob 中无 XML 格式 entitlements（可能为 DER，暂不解析）")
                                    .font(.footnote).foregroundColor(.secondary)
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                } else if !errorText.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundColor(.orange)
                        Text(errorText).foregroundColor(.secondary)
                    }
                } else {
                    ProgressView()
                }
            }
            .navigationTitle(item.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { presentationMode.wrappedValue.dismiss() }
                }
            }
            .onAppear { load() }
        }
        .navigationViewStyle(.stack)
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

    private func load() {
        let url = item.url
        Task.detached(priority: .userInitiated) {
            do {
                let i = try MachOParser.parse(url)
                await MainActor.run { info = i }
            } catch {
                await MainActor.run { errorText = "解析失败：\(error.localizedDescription)" }
            }
        }
    }
}
