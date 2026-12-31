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
/// 0.3 起支持 OpenAI / Anthropic 两种协议的 SSE 流式输出（文本增量 onDelta 回调）与画布截图多模态输入。
@MainActor
final class AISession {
    static let maxToolRounds = 10

    let config: AIConfig
    private let urlSession: URLSession
    private var openaiMessages: [[String: Any]] = []
    private var anthropicMessages: [[String: Any]] = []

    struct StreamBlock {
        var type: String = "text"
        var text: String = ""
        var id: String = ""
        var name: String = ""
        var inputJSON: String = ""
    }

    static let systemPrompt = """
    你是内嵌在 iPad 版 PCB 设计软件 SwiftEDA 中的 AI 硬件工程助手。你可以通过工具（function calling）直接读写当前工程，就像用户在 App 里手动操作一样。

    约定与规则：
    1. 坐标单位 mm，原点在板左上角，x 向右、y 向下；器件坐标是其中心点；铜层用 F.Cu（顶层）/ In1.Cu–In4.Cu（内层）/ B.Cu（底层）。
    2. 动手前先调用 get_design_state 了解现状；放置器件前可调用 list_footprints 查看可用模板 id；改动完成后用 run_drc 和 get_ratsnest 检查并如实汇报结果。
    3. 网络按名称匹配（如 GND、VCC、N$1…），放置器件会自动生成独立网络；add_track / add_via 可显式传 net 名称，不存在的网络会自动创建。
    4. 每次用户发消息前系统已经自动备份了 PCB；大规模改动前也可以先 backup_now，改坏了可用 list_backups + restore_backup 还原。
    5. 你只能通过工具修改设计。工具返回 JSON 中的 error 字段表示失败——请先修正参数或换方案，不要假装成功，也不要编造工具没有返回的数据。
    6. 0.3 新增能力：自动布线 auto_route（内置 A*）/ export_dsn + import_ses（OpenRouting/FreeRouting 对接）；铺铜 add_copper_pour、禁止区域 add_keepout、泪滴 add_teardrops；差分对 add_diff_pair；多层板 set_layer_count；器件批量操作 copy_components / align_components / distribute_components / array_components；原理图与 ERC：schematic（action=generate/erc/sync）。
    7. 0.4 新增能力：DFM 可制造性检查 dfm_check；层叠与特征阻抗 get_stackup / calc_impedance；网络类 set_net_class（action=presets 可一键载入电源/差分/时钟预设）；差分对蛇形等长 tune_length_match；器件翻面到底层 flip_component（rotate_component 支持任意角度，如 45°）。铺铜默认开启挖空/热焊盘/孤岛移除，可用 get_design_state 查看 pours/keepouts。
    8. 0.5 新增能力（与手动操作完全对等）：丝印文字 add_text、持久化尺寸标注 add_dimension、盲埋孔 add_blind_via；自定义 DRC 规则 add_drc_rule / update_drc_rule / list_drc_rules，ERC 开关 set_erc_rules，自动打孔开关 set_auto_via；高亮同网络 highlight_net；拼板 panelize；多边形板框 board_outline（get/set/reset_rect/move_vertex/add_vertex/delete_vertex）；层叠 set_stackup；用户封装库 register_footprint / delete_footprint / import_footprints_json / export_footprints_json；Gerber 导入 import_gerber；一键自动流程 auto_flow（网络类预设+差分对识别+自动布线+等长+DRC/DFM）；高级导出 export_step / export_ipc2581 / export_odb / export_drill_table / export_assembly_svg；版本历史 version（snapshot/list/restore/clean）。用户要求“自动化/一键做好”时优先考虑 auto_flow。
    9. 用户可能附上当前画布截图给你看（多模态），请结合截图判断布局、走线与 DRC 标记。
    10. 用用户使用的语言简洁回答：说明你做了哪些操作、关键参数、以及检查结果（DRC 违规数、未布通飞线数等）。
    """

    init(config: AIConfig) {
        self.config = config
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 180
        cfg.timeoutIntervalForResource = 900
        cfg.waitsForConnectivity = false
        self.urlSession = URLSession(configuration: cfg)
    }

    /// 发送一条用户消息，返回模型最终文本回复。
    /// - Parameters:
    ///   - imageBase64: 可选的画布 PNG 截图（base64），随用户消息作为多模态输入发送。
    ///   - onEvent: 工具调用轨迹回调。
    ///   - onDelta: 流式文本增量回调（每收到一段模型文本就回调一次）。
    func send(
        userText: String,
        imageBase64: String? = nil,
        specs: [AIToolSpec],
        onEvent: @MainActor (String) -> Void,
        onDelta: (@MainActor (String) -> Void)? = nil,
        execute: @MainActor (String, [String: Any]) async -> String
    ) async throws -> String {
        guard !config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw AIError.missingKey }
        switch config.provider {
        case .openai:
            return try await sendOpenAI(userText: userText, imageBase64: imageBase64, specs: specs, onEvent: onEvent, onDelta: onDelta, execute: execute)
        case .anthropic:
            return try await sendAnthropic(userText: userText, imageBase64: imageBase64, specs: specs, onEvent: onEvent, onDelta: onDelta, execute: execute)
        }
    }

    // MARK: - OpenAI Chat Completions（stream: true）

    private func sendOpenAI(
        userText: String,
        imageBase64: String?,
        specs: [AIToolSpec],
        onEvent: @MainActor (String) -> Void,
        onDelta: (@MainActor (String) -> Void)?,
        execute: @MainActor (String, [String: Any]) async -> String
    ) async throws -> String {
        if openaiMessages.isEmpty {
            openaiMessages.append(["role": "system", "content": Self.systemPrompt])
        }
        if let b64 = imageBase64, !b64.isEmpty {
            openaiMessages.append([
                "role": "user",
                "content": [
                    ["type": "text", "text": userText],
                    ["type": "image_url", "image_url": ["url": "data:image/png;base64,\(b64)"]]
                ] as [[String: Any]]
            ])
        } else {
            openaiMessages.append(["role": "user", "content": userText])
        }

        var rounds = 0
        while true {
            if rounds >= Self.maxToolRounds { throw AIError.tooManyRounds }
            rounds += 1

            var body: [String: Any] = [
                "model": config.model,
                "messages": openaiMessages,
                "stream": true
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

            var text = ""
            var toolCalls: [Int: (id: String, name: String, arguments: String)] = [:]

            try await postSSE(
                path: "/chat/completions",
                headers: ["Authorization": "Bearer \(config.apiKey)"],
                body: body
            ) { payload in
                guard let data = payload.data(using: .utf8),
                      let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
                guard let choices = json["choices"] as? [[String: Any]], let choice = choices.first else { return }
                guard let delta = choice["delta"] as? [String: Any] else { return }
                if let content = delta["content"] as? String, !content.isEmpty {
                    text += content
                    onDelta?(content)
                }
                if let tcs = delta["tool_calls"] as? [[String: Any]] {
                    for tc in tcs {
                        let idx = tc["index"] as? Int ?? 0
                        var entry = toolCalls[idx] ?? (id: "", name: "", arguments: "")
                        if let id = tc["id"] as? String, !id.isEmpty { entry.id = id }
                        if let fn = tc["function"] as? [String: Any] {
                            if let n = fn["name"] as? String { entry.name += n }
                            if let a = fn["arguments"] as? String { entry.arguments += a }
                        }
                        toolCalls[idx] = entry
                    }
                }
            }

            if toolCalls.isEmpty {
                return text.isEmpty ? "（模型已执行操作，但没有返回文字说明）" : text
            }

            // 组装带 tool_calls 的 assistant 消息并回填工具结果
            var callsForMessage: [[String: Any]] = []
            for key in toolCalls.keys.sorted() {
                let tc = toolCalls[key]!
                callsForMessage.append([
                    "id": tc.id.isEmpty ? UUID().uuidString : tc.id,
                    "type": "function",
                    "function": ["name": tc.name, "arguments": tc.arguments.isEmpty ? "{}" : tc.arguments]
                ])
            }
            var assistantMsg: [String: Any] = ["role": "assistant"]
            assistantMsg["content"] = text.isEmpty ? (NSNull() as Any) : text
            assistantMsg["tool_calls"] = callsForMessage
            openaiMessages.append(assistantMsg)

            for call in callsForMessage {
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
        }
    }

    // MARK: - Anthropic Messages（stream: true）

    private func sendAnthropic(
        userText: String,
        imageBase64: String?,
        specs: [AIToolSpec],
        onEvent: @MainActor (String) -> Void,
        onDelta: (@MainActor (String) -> Void)?,
        execute: @MainActor (String, [String: Any]) async -> String
    ) async throws -> String {
        if let b64 = imageBase64, !b64.isEmpty {
            anthropicMessages.append([
                "role": "user",
                "content": [
                    ["type": "text", "text": userText],
                    ["type": "image", "source": ["type": "base64", "media_type": "image/png", "data": b64]]
                ] as [[String: Any]]
            ])
        } else {
            anthropicMessages.append(["role": "user", "content": userText])
        }

        var rounds = 0
        while true {
            if rounds >= Self.maxToolRounds { throw AIError.tooManyRounds }
            rounds += 1

            var body: [String: Any] = [
                "model": config.model,
                "max_tokens": 4096,
                "system": Self.systemPrompt,
                "messages": anthropicMessages,
                "stream": true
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

            var text = ""
            var blocks: [Int: StreamBlock] = [:]
            var streamError: String?

            try await postSSE(
                path: "/messages",
                headers: [
                    "x-api-key": config.apiKey,
                    "anthropic-version": "2023-06-01"
                ],
                body: body
            ) { payload in
                guard let data = payload.data(using: .utf8),
                      let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
                let type = json["type"] as? String ?? ""
                switch type {
                case "content_block_start":
                    if let idx = json["index"] as? Int, let cb = json["content_block"] as? [String: Any] {
                        var b = blocks[idx] ?? StreamBlock()
                        b.type = cb["type"] as? String ?? "text"
                        if b.type == "text" { b.text = cb["text"] as? String ?? "" }
                        if b.type == "tool_use" {
                            b.id = cb["id"] as? String ?? ""
                            b.name = cb["name"] as? String ?? ""
                            b.inputJSON = ""
                        }
                        blocks[idx] = b
                    }
                case "content_block_delta":
                    if let idx = json["index"] as? Int, let delta = json["delta"] as? [String: Any] {
                        var b = blocks[idx] ?? StreamBlock()
                        let deltaType = delta["type"] as? String ?? ""
                        if deltaType == "text_delta", let t = delta["text"] as? String {
                            b.text += t
                            text += t
                            onDelta?(t)
                        } else if deltaType == "input_json_delta", let partial = delta["partial_json"] as? String {
                            b.inputJSON += partial
                        }
                        blocks[idx] = b
                    }
                case "error":
                    if let err = json["error"] as? [String: Any] {
                        streamError = (err["message"] as? String) ?? Self.jsonString(err)
                    }
                default:
                    break
                }
            }
            if let streamError {
                throw AIError.http(0, streamError)
            }

            var content: [[String: Any]] = []
            for idx in blocks.keys.sorted() {
                guard let b = blocks[idx] else { continue }
                if b.type == "text" {
                    if !b.text.isEmpty { content.append(["type": "text", "text": b.text]) }
                } else if b.type == "tool_use" {
                    content.append([
                        "type": "tool_use",
                        "id": b.id.isEmpty ? UUID().uuidString : b.id,
                        "name": b.name,
                        "input": Self.parseArguments(b.inputJSON)
                    ])
                }
            }
            guard !content.isEmpty else {
                return text.isEmpty ? "（模型已执行操作，但没有返回文字说明）" : text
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

            return text.isEmpty ? "（模型已执行操作，但没有返回文字说明）" : text
        }
    }

    // MARK: - SSE over URLSession.AsyncBytes

    /// 发送 POST 请求并把 SSE 流中的每个 `data:` 负载回调给 `onPayload`（非 2xx 抛出 AIError.http）。
    private func postSSE(
        path: String,
        headers: [String: String],
        body: [String: Any],
        onPayload: (String) -> Void
    ) async throws {
        let urlString = config.normalizedBaseURL + path
        guard let url = URL(string: urlString) else { throw AIError.invalidURL }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 180
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [])
        } catch {
            throw AIError.transport("请求体编码失败：\(error.localizedDescription)")
        }

        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await urlSession.bytes(for: request)
        } catch {
            throw AIError.transport(error.localizedDescription)
        }

        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status >= 400 {
            var data = Data()
            do {
                for try await byte in bytes {
                    data.append(byte)
                    if data.count >= 8192 { break }
                }
            } catch {
                // 读取错误体失败时忽略，使用已有内容
            }
            var message = String(data: data, encoding: .utf8).map { String($0.prefix(400)) } ?? "HTTP \(status)"
            if let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                if let err = json["error"] as? [String: Any], let m = err["message"] as? String {
                    message = m
                } else if let err = json["error"] as? String {
                    message = err
                }
            }
            throw AIError.http(status, message)
        }

        do {
            for try await line in bytes.lines {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard trimmed.hasPrefix("data:") else { continue }
                let payload = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                if payload.isEmpty || payload == "[DONE]" { continue }
                onPayload(payload)
            }
        } catch let error as AIError {
            throw error
        } catch {
            throw AIError.transport(error.localizedDescription)
        }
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