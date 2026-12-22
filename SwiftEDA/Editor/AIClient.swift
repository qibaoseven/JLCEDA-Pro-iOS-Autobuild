import Foundation

/// 当前生效的 AI 供应商配置。
struct AIConfig {
    let provider: AIProviderKind
    let baseURL: String
    let model: String
    let apiKey: String

    var normalizedBaseURL: String {
        var s = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }
}

enum AIError: LocalizedError {
    case missingKey
    case invalidURL
    case http(Int, String)
    case emptyResponse
    case tooManyRounds
    case transport(String)

    var errorDescription: String? {
        switch self {
        case .missingKey: return "未填写 API Key，请到「设置 → AI 服务」填写"
        case .invalidURL: return "Base URL 无效"
        case .http(let code, let message): return "请求失败（HTTP \(code)）：\(message)"
        case .emptyResponse: return "模型返回内容为空或格式无法识别"
        case .tooManyRounds: return "工具调用轮数过多，已中止（可能陷入循环）"
        case .transport(let message): return "网络错误：\(message)"
        }
    }
}

/// 一次 AI 对话会话：维护供应商原始消息历史，自动处理「请求 → 工具调用 → 回填结果 → 再请求」循环。
/// 支持 OpenAI Chat Completions（及兼容网关）与 Anthropic Messages 两种协议。
@MainActor
final class AISession {
    static let maxToolRounds = 10

    let config: AIConfig
    private let urlSession: URLSession
    private var openaiMessages: [[String: Any]] = []
    private var anthropicMessages: [[String: Any]] = []

    static let systemPrompt = """
    你是内嵌在 iPad 版 PCB 设计软件 SwiftEDA 中的 AI 硬件工程助手。你可以通过工具（function calling）直接读写当前工程，就像用户在 App 里手动操作一样。

    约定与规则：
    1. 坐标单位 mm，原点在板左上角，x 向右、y 向下；器件坐标是其中心点；铜层用 F.Cu（顶层）/ B.Cu（底层）。
    2. 动手前先调用 get_design_state 了解现状；放置器件前可调用 list_footprints 查看可用模板 id；改动完成后用 run_drc 和 get_ratsnest 检查并如实汇报结果。
    3. 网络按名称匹配（如 GND、VCC、N$1…），放置器件会自动生成独立网络；add_track / add_via 可显式传 net 名称，不存在的网络会自动创建。
    4. 每次用户发消息前系统已经自动备份了 PCB；大规模改动前也可以先 backup_now，改坏了可用 list_backups + restore_backup 还原。
    5. 你只能通过工具修改设计。工具返回 JSON 中的 error 字段表示失败——请先修正参数或换方案，不要假装成功，也不要编造工具没有返回的数据。
    6. 用用户使用的语言简洁回答：说明你做了哪些操作、关键参数、以及检查结果（DRC 违规数、未布通飞线数等）。
    """

    init(config: AIConfig) {
        self.config = config
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 180
        cfg.timeoutIntervalForResource = 600
        cfg.waitsForConnectivity = false
        self.urlSession = URLSession(configuration: cfg)
    }

    /// 发送一条用户消息，返回模型最终文本回复。工具调用过程通过 onEvent 实时回调（用于界面展示）。
    func send(
        userText: String,
        specs: [AIToolSpec],
        onEvent: @MainActor (String) -> Void,
        execute: @MainActor (String, [String: Any]) async -> String
    ) async throws -> String {
        guard !config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw AIError.missingKey }
        switch config.provider {
        case .openai:
            return try await sendOpenAI(userText: userText, specs: specs, onEvent: onEvent, execute: execute)
        case .anthropic:
            return try await sendAnthropic(userText: userText, specs: specs, onEvent: onEvent, execute: execute)
        }
    }

    // MARK: - OpenAI Chat Completions

    private func sendOpenAI(
        userText: String,
        specs: [AIToolSpec],
        onEvent: @MainActor (String) -> Void,
        execute: @MainActor (String, [String: Any]) async -> String
    ) async throws -> String {
        if openaiMessages.isEmpty {
            openaiMessages.append(["role": "system", "content": Self.systemPrompt])
        }
        openaiMessages.append(["role": "user", "content": userText])

        var rounds = 0
        while true {
            if rounds >= Self.maxToolRounds { throw AIError.tooManyRounds }
            rounds += 1

            var body: [String: Any] = [
                "model": config.model,
                "messages": openaiMessages
            ]
            if !specs.isEmpty {
                body["tools"] = specs.map { spec -> [String: Any] in
                    [
                        "type": "function",
                        "function": [
                            "name": spec.name,
                            "description": spec.description,
                            "parameters": spec.parameters
                        ]
                    ]
                }
                body["tool_choice"] = "auto"
            }

            let json = try await post(
                path: "/chat/completions",
                headers: ["Authorization": "Bearer \(config.apiKey)"],
                body: body
            )

            guard let choices = json["choices"] as? [[String: Any]],
                  let message = choices.first?["message"] as? [String: Any] else {
                throw AIError.emptyResponse
            }
            openaiMessages.append(message)

            if let toolCalls = message["tool_calls"] as? [[String: Any]], !toolCalls.isEmpty {
                for call in toolCalls {
                    let callID = call["id"] as? String ?? UUID().uuidString
                    let fn = call["function"] as? [String: Any] ?? [:]
                    let name = fn["name"] as? String ?? ""
                    let rawArgs = fn["arguments"] as? String ?? "{}"
                    let args = Self.parseArguments(rawArgs)
                    onEvent("🔧 \(name)(\(Self.brief(rawArgs, limit: 140)))")
                    let result = await execute(name, args)
                    onEvent(String(format: "   ↳ %@", Self.brief(result, limit: 220)))
                    openaiMessages.append([
                        "role": "tool",
                        "tool_call_id": callID,
                        "content": result
                    ])
                }
                continue
            }

            let text = (message["content"] as? String) ?? ""
            return text.isEmpty ? "（模型已执行操作，但没有返回文字说明）" : text
        }
    }

    // MARK: - Anthropic Messages

    private func sendAnthropic(
        userText: String,
        specs: [AIToolSpec],
        onEvent: @MainActor (String) -> Void,
        execute: @MainActor (String, [String: Any]) async -> String
    ) async throws -> String {
        anthropicMessages.append(["role": "user", "content": userText])

        var rounds = 0
        while true {
            if rounds >= Self.maxToolRounds { throw AIError.tooManyRounds }
            rounds += 1

            var body: [String: Any] = [
                "model": config.model,
                "max_tokens": 4096,
                "system": Self.systemPrompt,
                "messages": anthropicMessages
            ]
            if !specs.isEmpty {
                body["tools"] = specs.map { spec -> [String: Any] in
                    [
                        "name": spec.name,
                        "description": spec.description,
                        "input_schema": spec.parameters
                    ]
                }
            }

            let json = try await post(
                path: "/messages",
                headers: [
                    "x-api-key": config.apiKey,
                    "anthropic-version": "2023-06-01"
                ],
                body: body
            )

            guard let content = json["content"] as? [[String: Any]] else {
                throw AIError.emptyResponse
            }
            anthropicMessages.append(["role": "assistant", "content": content])

            let toolUses = content.filter { ($0["type"] as? String) == "tool_use" }
            if !toolUses.isEmpty {
                var results: [[String: Any]] = []
                for block in toolUses {
                    let toolUseID = block["id"] as? String ?? UUID().uuidString
                    let name = block["name"] as? String ?? ""
                    let input = block["input"] as? [String: Any] ?? [:]
                    onEvent("🔧 \(name)(\(Self.brief(Self.jsonString(input), limit: 140)))")
                    let result = await execute(name, input)
                    onEvent("   ↳ " + Self.brief(result, limit: 220))
                    results.append([
                        "type": "tool_result",
                        "tool_use_id": toolUseID,
                        "content": result
                    ])
                }
                anthropicMessages.append(["role": "user", "content": results])
                continue
            }

            let texts = content.compactMap { block -> String? in
                guard (block["type"] as? String) == "text" else { return nil }
                return block["text"] as? String
            }
            let text = texts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? "（模型已执行操作，但没有返回文字说明）" : text
        }
    }

    // MARK: - HTTP

    private func post(path: String, headers: [String: String], body: [String: Any]) async throws -> [String: Any] {
        let urlString = config.normalizedBaseURL + path
        guard let url = URL(string: urlString) else { throw AIError.invalidURL }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 180
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [])
        } catch {
            throw AIError.transport("请求体编码失败：\(error.localizedDescription)")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await urlSession.data(for: request)
        } catch {
            throw AIError.transport(error.localizedDescription)
        }

        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]

        if status >= 400 {
            var message = ""
            if let err = json["error"] as? [String: Any] {
                message = (err["message"] as? String) ?? Self.jsonString(err)
            } else if let errString = json["error"] as? String {
                message = errString
            } else {
                message = String(data: data, encoding: .utf8).map { String($0.prefix(400)) } ?? "HTTP \(status)"
            }
            throw AIError.http(status, message)
        }
        return json
    }

    // MARK: - Helpers

    static func parseArguments(_ raw: String) -> [String: Any] {
        guard let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) else { return [:] }
        if let dict = obj as? [String: Any] { return dict }
        return [:]
    }

    static func jsonString(_ object: Any) -> String {
        if let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
           let s = String(data: data, encoding: .utf8) {
            return s
        }
        return "\(object)"
    }

    static func brief(_ text: String, limit: Int) -> String {
        let oneLine = text.replacingOccurrences(of: "\n", with: " ")
        if oneLine.count <= limit { return oneLine }
        return String(oneLine.prefix(limit)) + "…"
    }
}