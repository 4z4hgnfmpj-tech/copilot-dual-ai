import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// MARK: - 错误

struct APIError: LocalizedError {
    var message: String
    var statusCode: Int?

    var errorDescription: String? { message }
}

struct ChatCompletionMessage: Codable, Equatable {
    var role: String
    var content: String

    init(role: String, content: String) {
        self.role = role
        self.content = content
    }
}

struct ProviderRequest {
    var config: ProviderConfig
    var apiKey: String
    var messages: [ChatCompletionMessage]
    var stream: Bool
}

// MARK: - OpenAI 兼容客户端（DeepSeek / MiniMax 同一套协议）

enum APIClient {

    // MARK: URL 拼装

    /// 把用户填的 Base URL 规整成 .../v1/chat/completions
    static func chatEndpoint(baseURL: String) -> URL? {
        var base = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if base.isEmpty { return nil }
        while base.hasSuffix("/") { base.removeLast() }
        if base.hasSuffix("/chat/completions") {
            return URL(string: base)
        }
        if !base.hasSuffix("/v1") {
            base += "/v1"
        }
        return URL(string: base + "/chat/completions")
    }

    /// .../v1 根地址，用于 /models
    static func apiRoot(baseURL: String) -> URL? {
        var base = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if base.isEmpty { return nil }
        while base.hasSuffix("/") { base.removeLast() }
        if base.hasSuffix("/chat/completions") {
            base = String(base.dropLast("/chat/completions".count))
        }
        if !base.hasSuffix("/v1") {
            base += "/v1"
        }
        return URL(string: base)
    }

    // MARK: 请求体

    static func makeURLRequest(_ request: ProviderRequest) throws -> URLRequest {
        guard let url = chatEndpoint(baseURL: request.config.baseURL) else {
            throw APIError(message: "Base URL 无效：\(request.config.baseURL)")
        }
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("Bearer \(request.apiKey)", forHTTPHeaderField: "Authorization")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        urlRequest.timeoutInterval = TimeInterval(max(15, request.config.timeoutSeconds))

        var body: [String: Any] = [
            "model": request.config.model,
            "messages": request.messages.map { ["role": $0.role, "content": $0.content] },
            "stream": request.stream
        ]
        if request.config.temperature > 0 {
            body["temperature"] = request.config.temperature
        }
        if request.config.maxTokens > 0 {
            body["max_tokens"] = request.config.maxTokens
        }
        // MiniMax 用 reasoning_effort 控制思考深度；M4 不允许关闭思考
        let effort = request.config.reasoningEffort.trimmingCharacters(in: .whitespaces)
        if !effort.isEmpty && request.config.id == .minimax {
            body["reasoning_effort"] = effort
        }
        // DeepSeek 用 thinking 开关思考模式
        if request.config.id == .deepseek {
            body["thinking"] = ["type": request.config.thinkingEnabled ? "enabled" : "disabled"]
        }
        urlRequest.httpBody = try JSONSerialization.data(withJSONObject: body)
        return urlRequest
    }

    // MARK: 数据结构

    struct MessagePayload: Decodable {
        var role: String?
        var content: String?
        var reasoning_content: String?
    }

    struct Choice: Decodable {
        var index: Int?
        var message: MessagePayload?
        var finish_reason: String?
    }

    struct Delta: Decodable {
        var role: String?
        var content: String?
        var reasoning_content: String?
    }

    struct DeltaChoice: Decodable {
        var index: Int?
        var delta: Delta?
        var finish_reason: String?
    }

    struct ErrorPayload: Decodable {
        var message: String?
        var type: String?
        var code: String?
    }

    struct ErrorEnvelope: Decodable {
        var error: ErrorPayload?
    }

    struct BaseResp: Decodable {
        var status_code: Int?
        var status_msg: String?
    }

    struct Usage: Decodable {
        var prompt_tokens: Int?
        var completion_tokens: Int?
        var total_tokens: Int?
    }

    struct ChatCompletionResponse: Decodable {
        var choices: [Choice]?
        var error: ErrorPayload?
        var base_resp: BaseResp?
        var usage: Usage?
    }

    struct ChunkResponse: Decodable {
        var choices: [DeltaChoice]?
        var error: ErrorPayload?
    }

    // MARK: 非流式

    static func complete(request: ProviderRequest) async throws -> ChatCompletionResponse {
        let urlRequest = try makeURLRequest(request)
        let (data, response) = try await URLSession.shared.data(for: urlRequest)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let text = String(decoding: data, as: UTF8.self)
        if status != 200 {
            throw APIError(message: errorMessage(status: status, body: text), statusCode: status)
        }
        return try decodeCompletion(text)
    }

    static func decodeCompletion(_ raw: String) throws -> ChatCompletionResponse {
        guard let data = raw.data(using: .utf8) else {
            throw APIError(message: "响应不是合法 UTF-8")
        }
        guard let parsed = try? JSONDecoder().decode(ChatCompletionResponse.self, from: data) else {
            throw APIError(message: "无法解析响应：\(String(raw.prefix(200)))")
        }
        if let base = parsed.base_resp, let code = base.status_code, code != 0 {
            throw APIError(message: base.status_msg ?? "上游返回错误码 \(code)")
        }
        if let error = parsed.error, let message = error.message {
            throw APIError(message: message)
        }
        return parsed
    }

    // MARK: 流式（SSE）

    static func stream(request: ProviderRequest,
                       onDelta: @escaping (String) -> Void,
                       onReasoning: @escaping (String) -> Void) async throws -> String {
        var urlRequest = try makeURLRequest(request)
        urlRequest.setValue("text/event-stream", forHTTPHeaderField: "Accept")

        let (bytes, response) = try await URLSession.shared.bytes(for: urlRequest)
        let http = response as? HTTPURLResponse
        let contentType = http?.value(forHTTPHeaderField: "Content-Type") ?? ""

        var raw = Data()
        var lineBuffer = Data()
        var fullText = ""
        var streamError: String?

        func handle(line: String) {
            let trimmed = line.trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
            guard trimmed.hasPrefix("data:") else { return }
            let payload = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            if payload.isEmpty || payload == "[DONE]" { return }
            guard let data = payload.data(using: .utf8),
                  let chunk = try? JSONDecoder().decode(ChunkResponse.self, from: data) else { return }
            if let error = chunk.error, let message = error.message {
                streamError = message
                return
            }
            guard let choice = chunk.choices?.first, let delta = choice.delta else { return }
            if let reasoning = delta.reasoning_content, !reasoning.isEmpty {
                onReasoning(reasoning)
            }
            if let content = delta.content, !content.isEmpty {
                fullText += content
                onDelta(content)
            }
        }

        for try await byte in bytes {
            raw.append(byte)
            if byte == 0x0A {
                let line = String(decoding: lineBuffer, as: UTF8.self)
                lineBuffer.removeAll(keepingCapacity: true)
                handle(line: line)
            } else {
                lineBuffer.append(byte)
            }
        }
        let tail = String(decoding: lineBuffer, as: UTF8.self)
        if !tail.isEmpty {
            handle(line: tail)
        }

        let status = http?.statusCode ?? 0
        if let message = streamError {
            throw APIError(message: message, statusCode: status)
        }
        if status != 200 {
            let body = String(decoding: raw, as: UTF8.self)
            throw APIError(message: errorMessage(status: status, body: body), statusCode: status)
        }

        if fullText.isEmpty && !contentType.contains("event-stream") {
            // 服务端忽略了 stream 参数，返回的是普通 JSON
            let parsed = try decodeCompletion(String(decoding: raw, as: UTF8.self))
            let content = parsed.choices?.first?.message?.content ?? ""
            let reasoning = parsed.choices?.first?.message?.reasoning_content ?? ""
            if !reasoning.isEmpty { onReasoning(reasoning) }
            if !content.isEmpty {
                onDelta(content)
            }
            return content
        }
        return fullText
    }

    // MARK: 模型列表（设置页测试连接）

    struct ModelListResponse: Decodable {
        struct Model: Decodable {
            var id: String?
        }
        var data: [Model]?
    }

    static func listModels(config: ProviderConfig, apiKey: String) async throws -> [String] {
        guard let root = apiRoot(baseURL: config.baseURL),
              let url = URL(string: root.absoluteString + "/models") else {
            throw APIError(message: "Base URL 无效：\(config.baseURL)")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 30
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let text = String(decoding: data, as: UTF8.self)
        if status != 200 {
            throw APIError(message: errorMessage(status: status, body: text), statusCode: status)
        }
        guard let parsed = try? JSONDecoder().decode(ModelListResponse.self, from: data) else {
            throw APIError(message: "无法解析模型列表")
        }
        return (parsed.data ?? []).compactMap { $0.id }.sorted()
    }

    // MARK: 错误文案

    static func errorMessage(status: Int, body: String) -> String {
        if let data = body.data(using: .utf8) {
            if let envelope = try? JSONDecoder().decode(ErrorEnvelope.self, from: data),
               let message = envelope.error?.message {
                return "HTTP \(status)：\(message)"
            }
            if let payload = try? JSONDecoder().decode(ErrorPayload.self, from: data),
               let message = payload.message {
                return "HTTP \(status)：\(message)"
            }
        }
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return "HTTP \(status)"
        }
        return "HTTP \(status)：\(String(trimmed.prefix(300)))"
    }
}
