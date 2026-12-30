import SwiftUI
import SwiftEDACore

/// 设置：AI 服务（OpenAI / Anthropic 供应商、模型、API Key）、AI 备份策略、编辑器选项、关于。
struct SettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @StateObject private var backups = BackupStore.shared
    @AppStorage("editor.allowFingerAnnotation") private var allowFingerAnnotation = true
    @State private var notice: String?
    /// 从编辑器内打开时传入，用于「一键还原备份到当前工程」。
    var model: EditorViewModel?

    init(model: EditorViewModel? = nil) {
        self.model = model
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    aiSection
                    backupSection
                    editorSection
                    aboutSection
                    if let notice {
                        Text(notice)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.edAccent)
                    }
                }
                .padding(20)
            }
            .background(Color.edBackground.ignoresSafeArea())
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.edAccent)
                }
            }
        }
        .presentationDetents([.large])
        .preferredColorScheme(.dark)
        .onAppear { backups.reload() }
    }

    // MARK: AI provider

    private var aiSection: some View {
        section(title: "AI 服务", icon: "sparkles") {
            Text("供应商")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.edTextTertiary)
            Picker("供应商", selection: $settings.aiProvider) {
                ForEach(AIProviderKind.allCases) { kind in
                    Text(kind.title).tag(kind)
                }
            }
            .pickerStyle(.segmented)

            if settings.aiProvider == .openai {
                inputRow("Base URL", text: $settings.openaiBaseURL, placeholder: AIProviderKind.openai.defaultBaseURL)
                inputRow("模型", text: $settings.openaiModel, placeholder: AIProviderKind.openai.defaultModel)
                secureRow("API Key", text: $settings.openaiAPIKey, placeholder: AIProviderKind.openai.keyPlaceholder)
            } else {
                inputRow("Base URL", text: $settings.anthropicBaseURL, placeholder: AIProviderKind.anthropic.defaultBaseURL)
                inputRow("模型", text: $settings.anthropicModel, placeholder: AIProviderKind.anthropic.defaultModel)
                secureRow("API Key", text: $settings.anthropicAPIKey, placeholder: AIProviderKind.anthropic.keyPlaceholder)
            }

            HStack(spacing: 7) {
                Circle()
                    .fill(settings.isAIConfigured ? Color.edSuccess : Color.edWarning)
                    .frame(width: 7, height: 7)
                Text(settings.isAIConfigured ? "已配置：AI 助手可用" : "尚未填写 API Key / 模型 / Base URL")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(settings.isAIConfigured ? Color.edSuccess : Color.edWarning)
                Spacer()
                Button("恢复默认地址") {
                    switch settings.aiProvider {
                    case .openai:
                        settings.openaiBaseURL = AIProviderKind.openai.defaultBaseURL
                    case .anthropic:
                        settings.anthropicBaseURL = AIProviderKind.anthropic.defaultBaseURL
                    }
                }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Color.edAccent)
            }

            hint("OpenAI 选项兼容任何 Chat Completions 网关（OneAPI / OpenRouter / DeepSeek 等），Base URL 以 /v1 结尾。密钥只保存在本机，不会上传到除该网关以外的任何地方。")
        }
    }

    // MARK: Backups

    private var backupSection: some View {
        section(title: "AI 安全与备份", icon: "shield.checkered") {
            Toggle(isOn: $settings.aiBackupEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("每次发送 AI 消息前自动备份 PCB")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Color.edTextPrimary)
                    Text("默认开启。AI 改坏了可以一键还原。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.edTextTertiary)
                }
            }
            .tint(Color.edAccent)

            Stepper(value: $settings.backupRetentionDays, in: 1...60) {
                HStack {
                    Text("备份保留天数")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Color.edTextPrimary)
                    Spacer()
                    Text("\(settings.backupRetentionDays) 天")
                        .font(.system(size: 14, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Color.edAccent)
                }
            }

            HStack(spacing: 8) {
                Text("当前共 \(backups.backups.count) 份备份")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.edTextSecondary)
                Spacer()
                Button("清理过期备份") {
                    let removed = backups.prune(retentionDays: settings.backupRetentionDays)
                    notice = removed > 0 ? "已清理 \(removed) 份超过 \(settings.backupRetentionDays) 天的备份" : "没有过期的备份"
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.edAccent)
            }

            if let latest = backups.backups.first {
                Text("最近备份：\(latest.id)\n\(latest.componentCount) 器件 · \(latest.trackCount) 走线 · \(Self.formatted(latest.createdAt))")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(Color.edTextTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !backups.backups.isEmpty {
                Text("备份列表（保留最近 \(settings.backupRetentionDays) 天内的 \(backups.backups.count) 份）")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.edTextSecondary)
                    .padding(.top, 2)
                ForEach(backups.backups.prefix(20)) { item in
                    HStack(alignment: .center, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(Self.formatted(item.createdAt)) · \(item.reason)")
                                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                .foregroundStyle(Color.edTextPrimary)
                            Text("\(item.designName) · \(item.componentCount) 器件 · \(item.trackCount) 走线 · \(Self.size(item.sizeBytes))")
                                .font(.system(size: 10.5))
                                .foregroundStyle(Color.edTextTertiary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        if let model {
                            Button("还原") {
                                if let d = backups.load(item) {
                                    model.restoreDesign(d, label: "已从备份还原 \(item.id.prefix(15))")
                                    notice = "已还原到 \(Self.formatted(item.createdAt)) 的备份（可撤销）"
                                } else {
                                    notice = "备份文件损坏，无法还原"
                                }
                            }
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.edAccent)
                            .buttonStyle(.plain)
                        }
                        Button(role: .destructive) {
                            backups.delete(item)
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Color.edDanger)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.05)))
                }
                if model == nil {
                    hint("在编辑器的 AI 面板里打开设置，可把任意一份备份一键还原到当前工程（还原前会先压入撤销栈，可再撤销）。")
                } else {
                    hint("点「还原」把该备份覆盖到当前工程；还原前当前状态会进撤销栈，点撤销即可回退。")
                }
            }

            Button(role: .destructive) {
                backups.removeAll()
                notice = "已删除全部备份"
            } label: {
                Label("删除全部备份", systemImage: "trash")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.edDanger)
            }
            .buttonStyle(.plain)
            .disabled(backups.backups.isEmpty)

            hint("备份存储在 Documents/Backups，文件名带时间戳；默认保留 7 天，过期会在下次备份或启动时自动清理。AI 也可以调用 backup_now / list_backups / restore_backup 工具。")
        }
    }

    // MARK: Editor

    private var editorSection: some View {
        section(title: "编辑器与输入", icon: "hand.draw") {
            Toggle(isOn: $allowFingerAnnotation) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("批注模式允许手指绘制")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Color.edTextPrimary)
                    Text("关闭：只有 Apple Pencil 能落笔，手指只负责平移/缩放（防误触）。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.edTextTertiary)
                }
            }
            .tint(Color.edAccent)

            hint("所有工具都可以用鼠标（悬停坐标、右键菜单、滚轮缩放）、触控板（双指平移/捏合缩放）、手指（单指操作 + 双指平移缩放）和 Apple Pencil（压感批注、悬停预览、双击切换批注、Pencil Pro 轻捏呼出快捷面板）使用。")
        }
    }

    // MARK: About

    private var aboutSection: some View {
        section(title: "关于", icon: "info.circle") {
            row("名称", "SwiftEDA（JLCEDA Pro iOS 原生重构）")
            row("版本", Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.4.0")
            row("核心库", "SwiftEDACore · 纯 Swift Package")
            row("渲染 / 批注", "CoreGraphics + PencilKit")
            row("AI 接口", "OpenAI Chat Completions / Anthropic Messages")
        }
    }

    // MARK: Building blocks

    private func section<Content: View>(title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.edAccent)
                Text(title)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Color.edTextPrimary)
                Spacer()
            }
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPanel(cornerRadius: 18)
    }

    private func inputRow(_ label: String, text: Binding<String>, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Color.edTextTertiary)
            TextField(placeholder, text: text)
                .font(.system(size: 13.5, design: .monospaced))
                .foregroundStyle(Color.edTextPrimary)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                .keyboardType(.URL)
                .padding(.horizontal, 11)
                .frame(height: 38)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.07)))
        }
    }

    private func secureRow(_ label: String, text: Binding<String>, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Color.edTextTertiary)
            SecureField(placeholder, text: text)
                .font(.system(size: 13.5, design: .monospaced))
                .foregroundStyle(Color.edTextPrimary)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                .padding(.horizontal, 11)
                .frame(height: 38)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.07)))
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(label)
                .font(.system(size: 12.5))
                .foregroundStyle(Color.edTextSecondary)
            Spacer(minLength: 8)
            Text(value)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Color.edTextPrimary)
                .multilineTextAlignment(.trailing)
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(Color.edTextTertiary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    private static func formatted(_ date: Date) -> String {
        dateFormatter.string(from: date)
    }

    private static func size(_ bytes: Int) -> String {
        if bytes >= 1_048_576 { return String(format: "%.1f MB", Double(bytes) / 1_048_576) }
        if bytes >= 1024 { return String(format: "%.1f KB", Double(bytes) / 1024) }
        return "\(bytes) B"
    }
}