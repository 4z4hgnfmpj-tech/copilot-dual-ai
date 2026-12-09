import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// OpenAI 兼容后端（DeepSeek / MiniMax 基础对话）
///
/// 两家都额外支持「服务端执行」的工具声明：
/// - DeepSeek: deepseek_web_search / deepseek_read_url（仅 deepseek-flash 模型）
/// - MiniMax 走 OpenAI 协议时没有服务端搜索，改由 Anthropic 后端处理
///
/// 客户端工具（本地工具 / MCP）走标准 function calling，由 AgentRunner 负责多轮循环。
struct OpenAIBackend: ChatBackend {
    let config: ProviderConfig
    let apiKey: String
    let systemPrompt: String
    /// 服务端执行型工具（DeepSeek 内置搜索 / 读链接）
    var serverTools: [String] = []

    func runOnce(history: [AgentTurn],
                 tools: [ToolSpec],
                 emit: @escaping (AgentEvent) -> Void) async throws -> AgentTurnResult {
        guard let url = APIClient.chatEndpoint(baseURL: config.baseURL) else {
            throw APIError(message: "Base URL 无效：\(config.baseURL)")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.timeoutInterval = TimeInterval(max(15, config.timeoutSeconds))

        var body: [String: Any] = [
            "model": config.model,
            "messages": Self.buildMessages(history, systemPrompt: systemPrompt),
            "stream": true
        ]
        if config.temperature > 0 { body["temperature"] = config.temperature }
        if config.maxTokens > 0 { body["max_tokens"] = config.maxTokens }
        if config.id == .minimax {
            let effort = config.reasoningEffort.trimmingCharacters(in: .whitespaces)
            if !effort.isEmpty { body["reasoning_effort"] = effort }
        }
        if config.id == .deepseek {
            body["thinking"] = ["type": config.thinkingEnabled ? "enabled" : "disabled"]
        }
        var toolArray: [[String: Any]] = []
        for name in serverTools {
            toolArray.append(["type": name])
        }
        toolArray.append(contentsOf: tools.map { $0.openAIFunction() })
        if !toolArray.isEmpty {
            body["tools"] = toolArray
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? 0
        var raw = Data()
        var lineBuffer = Data()
        var text = ""
        var reasoning = ""
        var citations: [String] = []
        var toolCallBuffer: [Int: (id: String, name: String, arguments: String)] = [:]
        var toolOrder: [Int] = []

        func handle(line: String) throws {
            let trimmed = line.trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
            guard trimmed.hasPrefix("data:") else { return }
            let payload = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            if payload.isEmpty || payload == "[DONE]" { return }
            guard let data = payload.data(using: .utf8),
                  let chunk = try? JSONDecoder().decode(OpenAIChunk.self, from: data) else { return }
            if let error = chunk.error, let message = error.message {
                throw APIError(message: message)
            }
            if let items = chunk.citations {
                citations.append(contentsOf: items)
            }
            guard let choice = chunk.choices?.first else { return }
            if let delta = choice.delta {
                if let reasoningPart = delta.reasoning_content, !reasoningPart.isEmpty {
                    reasoning += reasoningPart
                    emit(.reasoning(reasoningPart))
                }
                if let content = delta.content, !content.isEmpty {
                    text += content
                    emit(.text(content))
                }
                for call in delta.tool_calls ?? [] {
                    let index = call.index ?? 0
                    if toolCallBuffer[index] == nil {
                        toolCallBuffer[index] = (id: "", name: "", arguments: "")
                        toolOrder.append(index)
                    }
                    var entry = toolCallBuffer[index]!
                    if let id = call.id, !id.isEmpty { entry.id = id }
                    if let name = call.function?.name, !name.isEmpty { entry.name = name }
                    if let arguments = call.function?.arguments, !arguments.isEmpty {
                        entry.arguments += arguments
                    }
                    toolCallBuffer[index] = entry
                }
            }
        }

        for try await byte in bytes {
            raw.append(byte)
            if byte == 0x0A {
                let line = String(decoding: lineBuffer, as: UTF8.self)
                lineBuffer.removeAll(keepingCapacity: true)
                try handle(line: line)
            } else {
                lineBuffer.append(byte)
            }
        }
        let tail = String(decoding: lineBuffer, as: UTF8.self)
        if !tail.isEmpty { try handle(line: tail) }

        if status != 200 {
            throw APIError(message: APIClient.errorMessage(status: status, body: String(decoding: raw, as: UTF8.self)), statusCode: status)
        }

        var toolCalls: [ToolCallRequest] = []
        for index in toolOrder {
            guard let entry = toolCallBuffer[index] else { continue }
            toolCalls.append(ToolCallRequest(id: entry.id.isEmpty ? "call_\(index)" : entry.id,
                                              name: entry.name,
                                              argumentsJSON: entry.arguments.isEmpty ? "{}" : entry.arguments))
        }
        if !citations.isEmpty {
            emit(.citations(citations))
        }
        return AgentTurnResult(text: text, reasoning: reasoning, toolCalls: toolCalls, citations: citations)
    }

    // MARK: - 组装消息

    static func buildMessages(_ history: [AgentTurn], systemPrompt: String = "") -> [[String: Any]] {
        var messages: [[String: Any]] = []
        let trimmed = systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            messages.append(["role": "system", "content": trimmed])
        }
        for turn in history {
            switch turn.role {
            case .user:
                if turn.attachments.isEmpty {
                    messages.append(["role": "user", "content": turn.text])
                } else {
                    var parts: [[String: Any]] = []
                    if !turn.text.isEmpty {
                        parts.append(["type": "text", "text": turn.text])
                    }
                    for attachment in turn.attachments {
                        if attachment.isImage {
                            parts.append([
                                "type": "image_url",
                                "image_url": ["url": "data:\(attachment.mimeType);base64,\(attachment.base64)"]
                            ])
                        } else if let text = attachment.text {
                            parts.append(["type": "text", "text": "【附件：\(attachment.name)】\n\(text)"])
                        }
                    }
                    messages.append(["role": "user", "content": parts])
                }
            case .assistant:
                var message: [String: Any] = ["role": "assistant", "content": turn.text]
                if !turn.toolCalls.isEmpty {
                    message["tool_calls"] = turn.toolCalls.map { call in
                        [
                            "id": call.id,
                            "type": "function",
                            "function": ["name": call.name, "arguments": call.argumentsJSON]
                        ]
                    }
                }
                messages.append(message)
            case .tool:
                for result in turn.toolResults {
                    messages.append([
                        "role": "tool",
                        "tool_call_id": result.id,
                        "content": result.content
                    ])
                }
            }
        }
        return messages
    }

    // MARK: - 流式解析结构

    private struct OpenAIChunk: Decodable {
        struct Delta: Decodable {
            var content: String?
            var reasoning_content: String?
            var tool_calls: [ToolCallDelta]?
        }
        struct ToolCallDelta: Decodable {
            var index: Int?
            var id: String?
            var type: String?
            var function: FunctionCall?
        }
        struct FunctionCall: Decodable {
            var name: String?
            var arguments: String?
        }
        struct Choice: Decodable {
            var delta: Delta?
        }
        var choices: [Choice]?
        var error: APIErrorPayload?
        var citations: [String]?
    }
}

struct APIErrorPayload: Decodable {
    var message: String?
    var type: String?
    var code: String?
}
