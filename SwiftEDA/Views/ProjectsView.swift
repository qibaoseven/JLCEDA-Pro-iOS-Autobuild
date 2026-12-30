import SwiftUI
import UniformTypeIdentifiers
import SwiftEDACore

/// 打开编辑器时传递的会话数据。
struct EditorSession: Identifiable {
    let id = UUID()
    let design: Design
    let url: URL
}

/// 首页：新建工程（模板）+ 我的工程列表。
struct ProjectsView: View {
    @EnvironmentObject private var store: ProjectStore
    @State private var opened: EditorSession?
    @State private var pendingDelete: ProjectItem?
    @State private var renameTarget: ProjectItem?
    @State private var renameText: String = ""
    @State private var showSettings = false
    @State private var showKiCadImporter = false
    @State private var importErrorText: String?
    @EnvironmentObject private var settings: AppSettings

    private struct TemplateItem: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let icon: String
        let accentHex: UInt32
        let make: () -> Design
    }

    private let templates: [TemplateItem] = [
        TemplateItem(
            id: "blinky555",
            title: "NE555 闪烁灯",
            subtitle: "60×42 mm · 双面板 · 8 器件 · 已全部布通",
            icon: "bolt.fill",
            accentHex: 0x2DD4BF,
            make: { SampleDesigns.blinky555() }
        ),
        TemplateItem(
            id: "blank60",
            title: "空白板 60×40",
            subtitle: "从零开始放置器件与走线",
            icon: "square.dashed",
            accentHex: 0x60A5FA,
            make: { SampleDesigns.blank(name: "空白板", width: 60, height: 40) }
        ),
        TemplateItem(
            id: "blank80",
            title: "空白板 80×60",
            subtitle: "更大的布局空间",
            icon: "square.dashed",
            accentHex: 0xA78BFA,
            make: { SampleDesigns.blank(name: "空白板", width: 80, height: 60) }
        )
    ]

    var body: some View {
        ZStack {
            background
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    header
                    templatesSection
                    projectsSection
                    footer
                }
                .padding(.horizontal, 30)
                .padding(.top, 28)
                .padding(.bottom, 40)
                .frame(maxWidth: 1120, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
        .onAppear { store.reload() }
        .fullScreenCover(item: $opened) { session in
            EditorScreen(design: session.design, url: session.url)
                .environmentObject(store)
                .environmentObject(settings)
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
                .environmentObject(settings)
        }
        .fileImporter(isPresented: $showKiCadImporter, allowedContentTypes: [.item], allowsMultipleSelection: false) { result in
            handleImport(result)
        }
        .alert("导入失败", isPresented: Binding(
            get: { importErrorText != nil },
            set: { if !$0 { importErrorText = nil } }
        )) {
            Button("好", role: .cancel) { importErrorText = nil }
        } message: {
            Text(importErrorText ?? "")
        }
        .alert("重命名工程", isPresented: Binding(
            get: { renameTarget != nil },
            set: { if !$0 { renameTarget = nil } }
        )) {
            TextField("工程名称", text: $renameText)
            Button("取消", role: .cancel) { renameTarget = nil }
            Button("保存") {
                if let target = renameTarget {
                    store.rename(target, to: renameText)
                }
                renameTarget = nil
            }
        } message: {
            Text("输入新的工程名称")
        }
        .confirmationDialog(
            "删除「\(pendingDelete?.name ?? "")」？",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                if let item = pendingDelete { store.delete(item) }
                pendingDelete = nil
            }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("删除后无法恢复，工程文件将从本机移除。")
        }
    }

    // MARK: Background

    private var background: some View {
        ZStack {
            Color.edBackground
            RadialGradient(colors: [Color(hex: 0x123B3A, opacity: 0.55), Color.clear], center: .topLeading, startRadius: 20, endRadius: 620)
            RadialGradient(colors: [Color(hex: 0x1B2A5E, opacity: 0.45), Color.clear], center: .bottomTrailing, startRadius: 20, endRadius: 640)
        }
        .ignoresSafeArea()
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Text("SwiftEDA")
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .foregroundStyle(LinearGradient(colors: [Color.edTextPrimary, Color.edAccent], startPoint: .leading, endPoint: .trailing))
                    Text("MVP")
                        .font(.system(size: 11, weight: .heavy, design: .rounded))
                        .foregroundStyle(Color.edAccentDark)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.edAccent))
                }
                Text("纯 Swift 编写的 iPad 原生 PCB 查看与草图编辑器")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.edTextSecondary)
            }
            Spacer()
            HStack(spacing: 10) {
                VStack(alignment: .trailing, spacing: 6) {
                    badge(icon: "sparkles", text: settings.isAIConfigured ? "AI 助手已就绪 · \(settings.aiProvider.title)" : "AI 助手 · 在设置中配置供应商")
                    badge(icon: "pencil.tip", text: "Pencil 悬停 · 双击 · 轻捏 · 压感批注")
                    badge(icon: "lock.shield", text: "本地存储 · 离线可用")
                }
                Button {
                    showSettings = true
                } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Color.edTextPrimary)
                        .frame(width: 46, height: 46)
                        .glassPanel(cornerRadius: 23)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("设置")
            }
        }
    }

    private func badge(icon: String, text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 11, weight: .semibold))
            Text(text).font(.system(size: 12, weight: .medium))
        }
        .foregroundStyle(Color.edTextSecondary)
        .padding(.horizontal, 11)
        .frame(height: 28)
        .background(Capsule().fill(Color.white.opacity(0.06)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.07), lineWidth: 0.8))
    }

    // MARK: Templates

    private var templatesSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionTitle("新建工程", subtitle: "选择一个起点")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 290), spacing: 14)], spacing: 14) {
                ForEach(templates) { template in
                    Button {
                        createProject(from: template)
                    } label: {
                        HStack(spacing: 14) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(Color(hex: template.accentHex).opacity(0.15))
                                Image(systemName: template.icon)
                                    .font(.system(size: 20, weight: .semibold))
                                    .foregroundStyle(Color(hex: template.accentHex))
                            }
                            .frame(width: 48, height: 48)

                            VStack(alignment: .leading, spacing: 4) {
                                Text(template.title)
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(Color.edTextPrimary)
                                Text(template.subtitle)
                                    .font(.system(size: 12))
                                    .foregroundStyle(Color.edTextSecondary)
                                    .multilineTextAlignment(.leading)
                                    .lineLimit(2)
                            }
                            Spacer(minLength: 4)
                            Image(systemName: "plus.circle.fill")
                                .font(.system(size: 22))
                                .foregroundStyle(Color.edAccent)
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .glassPanel(cornerRadius: 18)
                    }
                    .buttonStyle(.plain)
                }
                Button {
                    showKiCadImporter = true
                } label: {
                    HStack(spacing: 14) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Color(hex: 0xF59E0B).opacity(0.15))
                            Image(systemName: "square.and.arrow.down")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(Color(hex: 0xF59E0B))
                        }
                        .frame(width: 48, height: 48)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("导入工程")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(Color.edTextPrimary)
                            Text("支持 KiCad .kicad_pcb、立创EDA 专业版 .epro/.epro2、标准版 .json（自动识别）")
                                .font(.system(size: 12))
                                .foregroundStyle(Color.edTextSecondary)
                                .multilineTextAlignment(.leading)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "arrow.down.doc.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(Color(hex: 0xF59E0B))
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassPanel(cornerRadius: 18)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: Projects

    private var projectsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                sectionTitle("我的工程", subtitle: store.projects.isEmpty ? nil : "\(store.projects.count) 个本地工程")
                Spacer()
            }
            if store.projects.isEmpty {
                emptyProjects
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 14)], spacing: 14) {
                    ForEach(store.projects) { item in
                        projectCard(item)
                    }
                }
            }
        }
    }

    private var emptyProjects: some View {
        HStack(spacing: 14) {
            Image(systemName: "tray")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(Color.edTextTertiary)
            VStack(alignment: .leading, spacing: 3) {
                Text("还没有工程").font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.edTextSecondary)
                Text("点上面的模板卡片创建一个，工程会自动保存在本机。").font(.system(size: 12)).foregroundStyle(Color.edTextTertiary)
            }
            Spacer()
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [6, 5])).foregroundStyle(Color.white.opacity(0.14)))
    }

    private func projectCard(_ item: ProjectItem) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.edAccent.opacity(0.13))
                    Image(systemName: "cpu").font(.system(size: 17, weight: .semibold)).foregroundStyle(Color.edAccent)
                }
                .frame(width: 40, height: 40)
                Spacer()
                Menu {
                    Button {
                        renameText = item.name
                        renameTarget = item
                    } label: {
                        Label("重命名", systemImage: "pencil")
                    }
                    Button(role: .destructive) {
                        pendingDelete = item
                    } label: {
                        Label("删除", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Color.edTextSecondary)
                        .frame(width: 34, height: 30)
                        .contentShape(Rectangle())
                }
            }
            Text(item.name)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color.edTextPrimary)
                .lineLimit(1)
            HStack(spacing: 12) {
                Label("\(item.componentCount) 器件", systemImage: "square.grid.2x2")
                Label("\(item.trackCount) 走线", systemImage: "scribble")
            }
            .font(.system(size: 12))
            .foregroundStyle(Color.edTextSecondary)
            HStack {
                Text(item.boardSummary)
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color.edTextSecondary)
                Spacer()
                Text(Self.dateFormatter.string(from: item.modifiedAt))
                    .font(.system(size: 11))
                    .foregroundStyle(Color.edTextTertiary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPanel(cornerRadius: 18)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .onTapGesture { openProject(item) }
        .contextMenu {
            Button {
                renameText = item.name
                renameTarget = item
            } label: {
                Label("重命名", systemImage: "pencil")
            }
            Button(role: .destructive) {
                pendingDelete = item
            } label: {
                Label("删除", systemImage: "trash")
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider().overlay(Color.white.opacity(0.08))
            Text("MVP 能力")
                .font(.system(size: 11, weight: .bold))
                .tracking(1.2)
                .foregroundStyle(Color.edTextTertiary)
            FlowLayout(spacing: 8, lineSpacing: 8) {
                ForEach(["缩放平移", "点选检查器", "拖动/旋转器件", "45° 走线", "过孔换层", "器件放置", "两点测量", "飞线 Ratsnest", "DRC 检查", "Pencil 批注", "Gerber / 钻孔导出"], id: \.self) { tag in
                    Text(tag)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.edTextSecondary)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(Capsule().fill(Color.white.opacity(0.05)))
                }
            }
        }
    }

    private func sectionTitle(_ title: String, subtitle: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(Color.edTextPrimary)
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.edTextTertiary)
            }
        }
    }

    // MARK: Actions

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            importErrorText = error.localizedDescription
        case .success(let urls):
            guard let url = urls.first else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                let name = url.deletingPathExtension().lastPathComponent
                let design = try Self.importDesign(from: data, name: name.isEmpty ? "导入工程" : name)
                guard let savedURL = store.create(from: design) else {
                    importErrorText = store.lastError ?? "保存导入的工程失败"
                    return
                }
                openProject(at: savedURL)
            } catch {
                importErrorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }

    /// 自动识别导入格式：KiCad (.kicad_pcb 文本) / 立创EDA 专业版 (.epro/.epro2 ZIP) / 立创EDA 标准版 (.json)。
    private static func importDesign(from data: Data, name: String) throws -> Design {
        // 1) 立创EDA 专业版归档：ZIP 内含 .epru
        if EasyEDAProImporter.isProArchive(data) {
            return try EasyEDAProImporter.parse(data, name: name).design
        }
        // 2) KiCad PCB 文本
        if let text = String(data: data, encoding: .utf8), looksLikeKiCad(text) {
            return try KiCADImporter.parse(text, name: name)
        }
        // 3) 立创EDA 标准版 JSON（工程对象或单板文档）
        if let first = data.first, first == 0x7B || first == 0x5B || first == 0x20 || first == 0x0A || first == 0xEF {
            return try EasyEDAStandardImporter.parse(data, name: name).design
        }
        // 4) 兼容无 BOM 的 KiCad latin1
        if let text = String(data: data, encoding: .isoLatin1), looksLikeKiCad(text) {
            return try KiCADImporter.parse(text, name: name)
        }
        throw EasyEDAImportError.notStandardJSON
    }

    private static func looksLikeKiCad(_ text: String) -> Bool {
        let head = text.prefix(400)
        return head.contains("(kicad_pcb")
    }

    private func createProject(from template: TemplateItem) {
        let design = template.make()
        guard let url = store.create(from: design) else { return }
        openProject(at: url)
    }

    private func openProject(_ item: ProjectItem) {
        openProject(at: item.url)
    }

    private func openProject(at url: URL) {
        do {
            let data = try Data(contentsOf: url)
            let design = try DesignCodec.decode(data)
            opened = EditorSession(design: design, url: url)
        } catch {
            store.lastError = "无法打开工程：\(error.localizedDescription)"
        }
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f
    }()
}