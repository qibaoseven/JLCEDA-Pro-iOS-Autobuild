import Foundation
import SwiftUI

/// AI 供应商类型。
enum AIProviderKind: String, CaseIterable, Identifiable {
    case openai
    case anthropic

    var id: String { rawValue }

    var title: String {
        switch self {
        case .openai: return "OpenAI 兼容"
        case .anthropic: return "Anthropic Claude"
        }
    }

    var defaultBaseURL: String {
        switch self {
        case .openai: return "https://api.openai.com/v1"
        case .anthropic: return "https://api.anthropic.com/v1"
        }
    }

    var defaultModel: String {
        switch self {
        case .openai: return "gpt-4o-mini"
        case .anthropic: return "claude-sonnet-4-5"
        }
    }

    var keyPlaceholder: String {
        switch self {
        case .openai: return "sk-..."
        case .anthropic: return "sk-ant-..."
        }
    }
}

/// 应用设置（UserDefaults 持久化）：AI 供应商 / 密钥、AI 备份策略等。
@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    private let defaults = UserDefaults.standard

    // MARK: AI provider

    @Published var aiProvider: AIProviderKind {
        didSet { defaults.set(aiProvider.rawValue, forKey: Keys.provider) }
    }
    @Published var openaiBaseURL: String {
        didSet { defaults.set(openaiBaseURL, forKey: Keys.openaiBase) }
    }
    @Published var openaiModel: String {
        didSet { defaults.set(openaiModel, forKey: Keys.openaiModel) }
    }
    @Published var openaiAPIKey: String {
        didSet { defaults.set(openaiAPIKey, forKey: Keys.openaiKey) }
    }
    @Published var anthropicBaseURL: String {
        didSet { defaults.set(anthropicBaseURL, forKey: Keys.anthropicBase) }
    }
    @Published var anthropicModel: String {
        didSet { defaults.set(anthropicModel, forKey: Keys.anthropicModel) }
    }
    @Published var anthropicAPIKey: String {
        didSet { defaults.set(anthropicAPIKey, forKey: Keys.anthropicKey) }
    }

    // MARK: AI safety

    /// 每次发送 AI 消息前自动备份 PCB（默认开启）。
    @Published var aiBackupEnabled: Bool {
        didSet { defaults.set(aiBackupEnabled, forKey: Keys.backupEnabled) }
    }
    /// 备份保留天数（默认 7 天）。
    @Published var backupRetentionDays: Int {
        didSet { defaults.set(backupRetentionDays, forKey: Keys.backupDays) }
    }

    private enum Keys {
        static let provider = "ai.provider"
        static let openaiBase = "ai.openai.baseURL"
        static let openaiModel = "ai.openai.model"
        static let openaiKey = "ai.openai.key"
        static let anthropicBase = "ai.anthropic.baseURL"
        static let anthropicModel = "ai.anthropic.model"
        static let anthropicKey = "ai.anthropic.key"
        static let backupEnabled = "ai.backup.enabled"
        static let backupDays = "ai.backup.retentionDays"
    }

    init() {
        let d = UserDefaults.standard
        aiProvider = AIProviderKind(rawValue: d.string(forKey: Keys.provider) ?? "") ?? .openai
        openaiBaseURL = (d.string(forKey: Keys.openaiBase)?.isEmpty == false) ? d.string(forKey: Keys.openaiBase)! : AIProviderKind.openai.defaultBaseURL
        openaiModel = (d.string(forKey: Keys.openaiModel)?.isEmpty == false) ? d.string(forKey: Keys.openaiModel)! : AIProviderKind.openai.defaultModel
        openaiAPIKey = d.string(forKey: Keys.openaiKey) ?? ""
        anthropicBaseURL = (d.string(forKey: Keys.anthropicBase)?.isEmpty == false) ? d.string(forKey: Keys.anthropicBase)! : AIProviderKind.anthropic.defaultBaseURL
        anthropicModel = (d.string(forKey: Keys.anthropicModel)?.isEmpty == false) ? d.string(forKey: Keys.anthropicModel)! : AIProviderKind.anthropic.defaultModel
        anthropicAPIKey = d.string(forKey: Keys.anthropicKey) ?? ""
        aiBackupEnabled = (d.object(forKey: Keys.backupEnabled) as? Bool) ?? true
        let days = (d.object(forKey: Keys.backupDays) as? Int) ?? 7
        backupRetentionDays = days > 0 ? days : 7
    }

    /// 当前启用的供应商配置。
    var activeConfig: AIConfig {
        switch aiProvider {
        case .openai:
            return AIConfig(provider: .openai, baseURL: openaiBaseURL, model: openaiModel, apiKey: openaiAPIKey)
        case .anthropic:
            return AIConfig(provider: .anthropic, baseURL: anthropicBaseURL, model: anthropicModel, apiKey: anthropicAPIKey)
        }
    }

    var isAIConfigured: Bool {
        !activeConfig.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !activeConfig.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !activeConfig.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}