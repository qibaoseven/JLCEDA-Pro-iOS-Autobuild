import SwiftUI
import SwiftEDACore

/// 一条对话项。
struct AIChatItem: Identifiable, Equatable {
    enum Role: String {
        case user, assistant, tool, error, info
    }
    let id = UUID()
    var role: Role
    var text: String
}

/// AI 助手对话状态机：自动备份 → 发送 → 工具调用 → 展示。
@MainActor
final class AIChatViewModel: ObservableObject {
    @Published var items: [AIChatItem] = []
    @Published var input: String = ""
    @Published var isSending = false
    @Published var statusText: String = ""
    /// 是否在发送时附带当前画布截图（多模态）。
    @Published var attachScreenshot: Bool = true
    /// 最近一次发送是否真的带上了截图。
    @Published var lastSentWithImage: Bool = false

    let model: EditorViewModel
    private let settings: AppSettings
    private let backups: BackupStore
    private var session: AISession?
    private var sessionSignature: String = ""

    init(model: EditorViewModel, settings: AppSettings, backups: BackupStore) {
        self.model = model
        self.settings = settings
        self.backups = backups
    }

    var isConfigured: Bool { settings.isAIConfigured }

    func clearConversation() {
        items.removeAll()
        session = nil
        sessionSignature = ""
        statusText = ""
    }

    private func currentSession() -> AISession {
        let config = settings.activeConfig
        let signature = "\(config.provider.rawValue)|\(config.normalizedBaseURL)|\(config.model)|\(config.apiKey)"
        if let session, sessionSignature == signature { return session }
        let fresh = AISession(config: config)
        session = fresh
        sessionSignature = signature
        return fresh
    }

    func send() async {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isSending else { return }
        guard settings.isAIConfigured else {
            items.append(AIChatItem(role: .error, text: "还没有配置 AI：请点左上角齿轮，在「设置 → AI 服务」里填写供应商与 API Key。"))
            return
        }
        input = ""
        isSending = true
        statusText = "思考中…"

        // 每次发消息前备份 PCB（设置里默认开启，保留 7 天）：防止误操作 / AI 改坏
        if settings.aiBackupEnabled {
            backups.prune(retentionDays: settings.backupRetentionDays)
            if let item = backups.createBackup(of: model.design, reason: "ai") {
                items.append(AIChatItem(role: .info, text: "已自动备份 PCB → \(item.id)"))
            } else {
                items.append(AIChatItem(role: .error, text: backups.lastError ?? "自动备份失败，已中止发送"))
                isSending = false
                statusText = ""
                return
            }
        }

        // 可选多模态：把当前画布渲染成 PNG（1200×840，较小体积）随消息发送
        var imageBase64: String?
        if attachScreenshot {
            if let png = BoardSnapshot.renderPNG(
                design: model.design,
                visibleLayers: model.visibleLayers,
                pixelSize: CGSize(width: 1200, height: 840)
            ) {
                imageBase64 = png.base64EncodedString()
            }
        }
        lastSentWithImage = imageBase64 != nil
        items.append(AIChatItem(role: .user, text: imageBase64 == nil ? text : text + "\n📷 附带当前画布截图"))
        let activeSession = currentSession()
        let api = PCBToolAPI(model: model, backupStore: backups, settings: settings)
        statusText = "思考中…"
        var streamingIndex: Int?

        do {
            let reply = try await activeSession.send(
                userText: text,
                imageBase64: imageBase64,
                specs: PCBToolAPI.specs,
                onEvent: { [weak self] line in
                    guard let self else { return }
                    self.items.append(AIChatItem(role: .tool, text: line))
                    self.statusText = line.hasPrefix("   ↳") ? "处理中…" : "调用工具…"
                },
                onDelta: { [weak self] delta in
                    guard let self else { return }
                    if let idx = streamingIndex, idx < self.items.count {
                        self.items[idx].text += delta
                    } else {
                        let item = AIChatItem(role: .assistant, text: delta)
                        self.items.append(item)
                        streamingIndex = self.items.count - 1
                    }
                    self.statusText = "回复中…"
                },
                execute: { name, args in
                    api.execute(name: name, arguments: args)
                }
            )
            if let idx = streamingIndex, idx < items.count {
                // 流式内容已完整显示；仅在流式过程中没收到任何增量时回退为最终文本
                if items[idx].text.isEmpty {
                    items[idx].text = reply
                }
            } else {
                items.append(AIChatItem(role: .assistant, text: reply))
            }
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            items.append(AIChatItem(role: .error, text: message))
        }

        isSending = false
        statusText = ""
    }
}

/// AI 助手面板：对话 + 工具调用轨迹 + 输入框。
struct AIChatView: View {
    @ObservedObject var model: EditorViewModel
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @StateObject private var vm: AIChatViewModel
    @State private var showSettings = false

    init(model: EditorViewModel) {
        self.model = model
        _vm = StateObject(wrappedValue: AIChatViewModel(model: model, settings: AppSettings.shared, backups: BackupStore.shared))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                statusStrip
                Divider().overlay(Color.white.opacity(0.08))
                messageList
                Divider().overlay(Color.white.opacity(0.08))
                inputBar
            }
            .background(Color.edBackground.ignoresSafeArea())
            .navigationTitle("AI 助手")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color.edTextSecondary)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.edAccent)
                }
            }
        }
        .presentationDetents([.large])
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showSettings) {
            SettingsView(model: model)
        }
    }

    // MARK: Status strip

    private var statusStrip: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(vm.isConfigured ? Color.edSuccess : Color.edWarning)
                .frame(width: 7, height: 7)
            Text(vm.isConfigured
                 ? "\(settings.aiProvider.title) · \(settings.activeConfig.model)"
                 : "未配置 AI 供应商")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.edTextSecondary)
                .lineLimit(1)
            Spacer()
            if settings.aiBackupEnabled {
                Label("发消息前自动备份 · 保留 \(settings.backupRetentionDays) 天", systemImage: "clock.arrow.circlepath")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.edTextTertiary)
                    .lineLimit(1)
            }
            Button {
                vm.clearConversation()
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.edTextSecondary)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(vm.items.isEmpty || vm.isSending)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    // MARK: Messages

    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if vm.items.isEmpty {
                        emptyState
                    }
                    ForEach(vm.items) { item in
                        bubble(item)
                            .id(item.id)
                    }
                    if vm.isSending {
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                                .tint(Color.edAccent)
                            Text(vm.statusText.isEmpty ? "处理中…" : vm.statusText)
                                .font(.system(size: 12))
                                .foregroundStyle(Color.edTextSecondary)
                        }
                        .padding(.vertical, 4)
                        .id("sending-indicator")
                    }
                }
                .padding(16)
            }
            .onChange(of: vm.items.count) { _, _ in
                if let last = vm.items.last {
                    withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
            .onChange(of: vm.items.last?.text) { _, _ in
                if let last = vm.items.last {
                    proxy.scrollTo(last.id, anchor: .bottom)
                }
            }
            .onChange(of: vm.isSending) { _, sending in
                if sending {
                    withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("sending-indicator", anchor: .bottom) }
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "sparkles")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Color.edAccent)
                Text("用一句话改板")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(Color.edTextPrimary)
            }
            Text("AI 通过和手动操作完全相同的 PCB 工具接口工作：查看设计、放置/移动/旋转/删除器件、走线、打过孔、改规则、跑 DRC、自动布线、铺铜/禁止区/泪滴/差分对、多层板、器件阵列/对齐、原理图与 ERC、导出制造文件、备份与恢复。回复为流式输出；发送时可附带当前画布截图让它“看着板子改”。每次发消息前会自动备份 PCB（可在设置里关闭，默认保留 7 天）。")
                .font(.system(size: 13))
                .foregroundStyle(Color.edTextSecondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 8) {
                Text("试试这样问")
                    .font(.system(size: 11, weight: .bold))
                    .tracking(1)
                    .foregroundStyle(Color.edTextTertiary)
                ForEach([
                    "看一下现在板子上的 DRC 和未布通飞线，告诉我哪里需要处理",
                    "在 (20, 12) 放一个 DIP-8，位号 U2，值 NE555",
                    "把 R1 移到 (30, 10)，再检查一次间距",
                    "从 C1 的 1 脚到 U1 的 1 脚用顶层 0.3mm 线加一段 GND 走线，然后跑 DRC"
                ], id: \.self) { example in
                    Button {
                        vm.input = example
                    } label: {
                        HStack(alignment: .top, spacing: 7) {
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(Color.edAccent)
                                .padding(.top, 3)
                            Text(example)
                                .font(.system(size: 12.5))
                                .foregroundStyle(Color.edTextSecondary)
                                .multilineTextAlignment(.leading)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.05)))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.top, 8)
    }

    private func bubble(_ item: AIChatItem) -> some View {
        HStack {
            if item.role == .user { Spacer(minLength: 40) }
            switch item.role {
            case .user:
                Text(item.text)
                    .font(.system(size: 14))
                    .foregroundStyle(Color.edAccentDark)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(Color.edAccent))
                    .textSelection(.enabled)

            case .assistant:
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.edAccent)
                        .padding(.top, 3)
                    Text(item.text)
                        .font(.system(size: 14))
                        .foregroundStyle(Color.edTextPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.06)))

            case .tool:
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "wrench.and.screwdriver")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.edTextTertiary)
                        .padding(.top, 2)
                    Text(item.text)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(Color.edTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.black.opacity(0.22)))

            case .info:
                HStack(spacing: 6) {
                    Image(systemName: "shield.checkered")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.edSuccess)
                    Text(item.text)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(Color.edTextSecondary)
                        .lineLimit(2)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().fill(Color.edSuccess.opacity(0.10)))

            case .error:
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.edDanger)
                        .padding(.top, 1)
                    Text(item.text)
                        .font(.system(size: 13))
                        .foregroundStyle(Color.edTextPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                .padding(11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.edDanger.opacity(0.14)))
            }
            if item.role == .user { Spacer(minLength: 0) }
        }
    }

    // MARK: Input bar

    private var inputBar: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Button {
                    vm.attachScreenshot.toggle()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: vm.attachScreenshot ? "photo.badge.checkmark.fill" : "photo")
                            .font(.system(size: 11, weight: .semibold))
                        Text(vm.attachScreenshot ? "附带画布截图 · 开" : "附带画布截图 · 关")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(vm.attachScreenshot ? Color.edAccent : Color.edTextTertiary)
                    .padding(.horizontal, 9)
                    .frame(height: 26)
                    .background(Capsule().fill(vm.attachScreenshot ? Color.edAccent.opacity(0.16) : Color.white.opacity(0.05)))
                }
                .buttonStyle(.plain)
                .disabled(vm.isSending)
                Spacer()
                Text(vm.attachScreenshot ? "视觉模型可看到当前布局/走线/DRC 标记" : "纯文本模式")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.edTextTertiary)
                    .lineLimit(1)
            }
            inputRow
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .background(Color(hex: 0x0A0E14))
    }

    private var inputRow: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("描述你想做的 PCB 修改…", text: $vm.input, axis: .vertical)
                .lineLimit(1...4)
                .font(.system(size: 14))
                .foregroundStyle(Color.edTextPrimary)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.07)))
                .disabled(vm.isSending)

            Button {
                Task { await vm.send() }
            } label: {
                ZStack {
                    Circle().fill(vm.isSending || vm.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? Color.edAccent.opacity(0.35) : Color.edAccent)
                    if vm.isSending {
                        ProgressView().controlSize(.small).tint(Color.edAccentDark)
                    } else {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(Color.edAccentDark)
                    }
                }
                .frame(width: 40, height: 40)
            }
            .buttonStyle(.plain)
            .disabled(vm.isSending || vm.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }
}