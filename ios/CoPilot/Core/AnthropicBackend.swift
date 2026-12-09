import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Anthropic Messages 协议后端 —— MiniMax 用它接内置 web_search（服务端执行）。
///
/// 端点：{base}/v1/messages，鉴权头 x-api-key，协议版本 anthropic-version: 2023-06-01
/// 服务端工具：{"type": "web_search_20250305", "name": "web_search"}
/// 客户端工具用标准 tool_use / tool_result 块，由 AgentRunner 负责多轮循环。
struct AnthropicBackend: ChatBackend {
    let config: ProviderConfig
    let apiKey: String
    let systemPrompt: String
    /// 服务端工具类型，如 web_search_20250305
    var serverTools: [String] = []

    private var endpoint: URL? {
        var base = config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        if base.hasSuffix("/v1/messages") { return URL(string: base) }
        if base.hasSuffix("/v1") { base = String(base.dropLast(3)) }
        if base.hasSuffix("/anthropic") { return URL(string: base + "/v1/messages") }
        return URL(string: base + "/anthropic/v1/messages")
    }

    func runOnce(history: [AgentTurn],
                 tools: [ToolSpec],
                 emit: @escaping (AgentEvent) -> Void) async throws -> AgentTurnResult {
        guard let url = endpoint else {
            throw APIError(message: "Anthropic 端点无效：\(config.baseURL)")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.timeoutInterval = TimeInterval(max(15, config.timeoutSeconds))

        var body: [String: Any] = [
            "model": config.model,
            "max_tokens": max(1024, config.maxTokens),
            "messages": Self.buildMessages(history),
            "stream": true
        ]
        let trimmedSystem = systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedSystem.isEmpty { body["system"] = trimmedSystem }
        let effort = config.reasoningEffort.trimmingCharacters(in: .whitespaces)
        if !effort.isEmpty { body["output_config"] = ["effort": effort] }
        var toolArray: [[String: Any]] = []
        for name in serverTools {
            toolArray.append(["type": name, "name": name])
        }
        toolArray.append(contentsOf: tools.map { $0.anthropicTool() })
        if !toolArray.isEmpty { body["tools"] = toolArray }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? 0
        var raw = Data()
        var lineBuffer = Data()
        var text = ""
        var reasoning = ""
        var citations: [String] = []
        var toolCalls: [ToolCallRequest] = []
        var blockIndex = 0
        var blockKind: [Int: String] = [:]
        var pendingToolID: [Int: String] = [:]
        var pendingToolName: [Int: String] = [:]
        var pendingToolJSON: [Int: String] = [:]

        func handle(event: String?, payload: String) throws {
            guard let data = payload.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
            let type = (object["type"] as? String) ?? event ?? ""
            switch type {
            case "content_block_start":
                let index = (object["index"] as? Int) ?? 0
                blockIndex = index
                let block = object["content_block"] as? [String: Any]
                let kind = (block?["type"] as? String) ?? ""
                blockKind[index] = kind
                if kind == "tool_use" {
                    pendingToolID[index] = (block?["id"] as? String) ?? "toolu_\(index)"
                    pendingToolName[index] = (block?["name"] as? String) ?? ""
                    pendingToolJSON[index] = ""
                    if let input = block?["input"] as? [String: Any],
                       let encoded = try? JSONSerialization.data(withJSONObject: input) {
                        pendingToolJSON[index] = String(decoding: encoded, as: UTF8.self)
                    }
                }
                if kind == "web_search_tool_result" {
                    if let content = block?["content"] as? [[String: Any]] {
                        for item in content {
                            if let url = item["url"] as? String { citations.append(url) }
                        }
                    }
                }
            case "content_block_delta":
                let index = (object["index"] as? Int) ?? 0
                let delta = object["delta"] as? [String: Any]
                let deltaType = (delta?["type"] as? String) ?? ""
                if deltaType == "text_delta", let chunk = delta?["text"] as? String {
                    text += chunk
                    emit(.text(chunk))
                } else if deltaType == "thinking_delta", let chunk = delta?["thinking"] as? String {
                    reasoning += chunk
                    emit(.reasoning(chunk))
                } else if deltaType == "input_json_delta", let partial = delta?["partial_json"] as? String {
                    pendingToolJSON[index, default: ""] += partial
                }
            case "error":
                let error = object["error"] as? [String: Any]
                throw APIError(message: (error?["message"] as? String) ?? "未知错误")
            default:
                break
            }
        }

        var currentEvent: String? = nil
        for try await byte in bytes {
            raw.append(byte)
            if byte == 0x0A {
                let line = String(decoding: lineBuffer, as: UTF8.self)
                lineBuffer.removeAll(keepingCapacity: true)
                let trimmed = line.trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
                if trimmed.hasPrefix("event:") {
                    currentEvent = String(trimmed.dropFirst(6)).trimmingCharacters(in: .whitespaces)
                } else if trimmed.hasPrefix("data:") {
                    let payload = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                    if !payload.isEmpty && payload != "[DONE]" {
                        try handle(event: currentEvent, payload: payload)
                    }
                    currentEvent = nil
                }
            } else {
                lineBuffer.append(byte)
            }
        }
        let tail = String(decoding: lineBuffer, as: UTF8.self)
        if tail.hasPrefix("data:") {
            let payload = String(tail.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            if !payload.isEmpty && payload != "[DONE]" {
                try handle(event: currentEvent, payload: payload)
            }
        }

        if status != 200 {
            throw APIError(message: APIClient.errorMessage(status: status, body: String(decoding: raw, as: UTF8.self)), statusCode: status)
        }

        for index in pendingToolName.keys.sorted() {
            toolCalls.append(ToolCallRequest(id: pendingToolID[index] ?? "toolu_\(index)",
                                             name: pendingToolName[index] ?? "",
                                             argumentsJSON: pendingToolJSON[index] ?? "{}"))
        }
        if !citations.isEmpty {
            emit(.citations(citations))
        }
        return AgentTurnResult(text: text, reasoning: reasoning, toolCalls: toolCalls, citations: citations)
    }

    // MARK: - 组装消息

    static func buildMessages(_ history: [AgentTurn]) -> [[String: Any]] {
        var messages: [[String: Any]] = []
        for turn in history {
            switch turn.role {
            case .user:
                var blocks: [[String: Any]] = []
                if !turn.text.isEmpty {
                    blocks.append(["type": "text", "text": turn.text])
                }
                for attachment in turn.attachments {
                    if attachment.isImage {
                        blocks.append([
                            "type": "image",
                            "source": ["type": "base64", "media_type": attachment.mimeType, "data": attachment.base64]
                        ])
                    } else if let text = attachment.text {
                        blocks.append(["type": "text", "text": "【附件：\(attachment.name)】\n\(text)"])
                    }
                }
                if blocks.isEmpty { blocks.append(["type": "text", "text": ""]) }
                messages.append(["role": "user", "content": blocks])
            case .assistant:
                var blocks: [[String: Any]] = []
                if !turn.text.isEmpty {
                    blocks.append(["type": "text", "text": turn.text])
                }
                for call in turn.toolCalls {
                    var input: Any = [:]
                    if let data = call.argumentsJSON.data(using: .utf8),
                       let parsed = try? JSONSerialization.jsonObject(with: data) {
                        input = parsed
                    }
                    blocks.append(["type": "tool_use", "id": call.id, "name": call.name, "input": input])
                }
                if blocks.isEmpty { blocks.append(["type": "text", "text": ""]) }
                messages.append(["role": "assistant", "content": blocks])
            case .tool:
                var blocks: [[String: Any]] = []
                for result in turn.toolResults {
                    blocks.append([
                        "type": "tool_result",
                        "tool_use_id": result.id,
                        "content": result.content,
                        "is_error": result.isError
                    ])
                }
                if !blocks.isEmpty {
                    messages.append(["role": "user", "content": blocks])
                }
            }
        }
        return messages
    }
}
