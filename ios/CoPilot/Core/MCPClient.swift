import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// MCP（Model Context Protocol）客户端 —— 通过 Streamable HTTP 连接你自己的 MCP server。
///
/// 支持：initialize / notifications/initialized / tools/list / tools/call
/// 响应既可能是普通 JSON，也可能是 SSE（text/event-stream），这里两种都处理。
final class MCPClient {
    struct ToolInfo {
        var name: String
        var description: String
        var inputSchema: [String: Any]
    }

    enum MCPError: LocalizedError {
        case badURL
        case transport(String)
        case rpc(code: Int, message: String)
        case noResult

        var errorDescription: String? {
            switch self {
            case .badURL: return "MCP 地址无效"
            case .transport(let message): return "MCP 连接失败：\(message)"
            case .rpc(let code, let message): return "MCP 返回错误 \(code)：\(message)"
            case .noResult: return "MCP 没有返回结果"
            }
        }
    }

    let config: MCPServerConfig
    private var sessionID: String?
    private var requestCounter = 0
    private var initialized = false

    init(config: MCPServerConfig) {
        self.config = config
    }

    // MARK: - 底层传输

    private func send(method: String, params: [String: Any]?, notification: Bool = false) async throws -> Any? {
        guard let url = URL(string: config.url) else { throw MCPError.badURL }
        requestCounter += 1
        var payload: [String: Any] = ["jsonrpc": "2.0", "method": method]
        if !notification {
            payload["id"] = requestCounter
        }
        if let params {
            payload["params"] = params
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("CoPilot-iOS/1.1", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 60
        if let sessionID {
            request.setValue(sessionID, forHTTPHeaderField: "Mcp-Session-Id")
        }
        if !config.authValue.isEmpty {
            let header = config.authHeaderName.isEmpty ? "Authorization" : config.authHeaderName
            let value = header.lowercased() == "authorization"
                ? "Bearer \(config.authValue)"
                : config.authValue
            request.setValue(value, forHTTPHeaderField: header)
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: request)
        let http = response as? HTTPURLResponse
        if let http, !(200..<300).contains(http.statusCode) {
            let text = String(decoding: data, as: UTF8.self)
            throw MCPError.transport("HTTP \(http.statusCode)：\(String(text.prefix(200)))")
        }
        if let newSession = http?.value(forHTTPHeaderField: "Mcp-Session-Id"), !newSession.isEmpty {
            sessionID = newSession
        }
        if notification || data.isEmpty {
            return nil
        }

        let object = try parseBody(data, contentType: http?.value(forHTTPHeaderField: "Content-Type"))
        if let dict = object as? [String: Any] {
            if let error = dict["error"] as? [String: Any] {
                let code = (error["code"] as? Int) ?? -1
                let message = (error["message"] as? String) ?? "未知错误"
                throw MCPError.rpc(code: code, message: message)
            }
            if let result = dict["result"] {
                return result
            }
        }
        throw MCPError.noResult
    }

    /// 兼容普通 JSON 与 SSE 两种响应
    private func parseBody(_ data: Data, contentType: String?) throws -> Any? {
        if let contentType, contentType.contains("text/event-stream") {
            let text = String(decoding: data, as: UTF8.self)
            for line in text.split(separator: "\n") {
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard trimmed.hasPrefix("data:") else { continue }
                let payload = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                if payload.isEmpty || payload == "[DONE]" { continue }
                if let parsed = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) {
                    return parsed
                }
            }
            return nil
        }
        return try JSONSerialization.jsonObject(with: data)
    }

    // MARK: - MCP 方法

    func initialize() async throws {
        if initialized { return }
        _ = try await send(method: "initialize", params: [
            "protocolVersion": "2025-06-18",
            "capabilities": [:],
            "clientInfo": ["name": "CoPilot", "version": "1.1.0"]
        ])
        _ = try await send(method: "notifications/initialized", params: nil, notification: true)
        initialized = true
    }

    func listTools() async throws -> [ToolInfo] {
        try await initialize()
        guard let result = try await send(method: "tools/list", params: nil) as? [String: Any] else {
            throw MCPError.noResult
        }
        let tools = (result["tools"] as? [[String: Any]]) ?? []
        return tools.map { tool in
            ToolInfo(
                name: (tool["name"] as? String) ?? "",
                description: (tool["description"] as? String) ?? "",
                inputSchema: (tool["inputSchema"] as? [String: Any]) ?? ["type": "object", "properties": [:]]
            )
        }
    }

    func callTool(name: String, arguments: [String: Any]) async throws -> String {
        try await initialize()
        guard let result = try await send(method: "tools/call", params: [
            "name": name,
            "arguments": arguments
        ]) as? [String: Any] else {
            throw MCPError.noResult
        }
        if let isError = result["isError"] as? Bool, isError {
            let text = Self.flattenContent(result["content"])
            throw MCPError.transport(text.isEmpty ? "工具返回错误" : text)
        }
        return Self.flattenContent(result["content"])
    }

    /// 把 MCP 的 content 块拼成纯文本
    static func flattenContent(_ content: Any?) -> String {
        guard let blocks = content as? [[String: Any]] else {
            if let text = content as? String { return text }
            return ""
        }
        var parts: [String] = []
        for block in blocks {
            if let text = block["text"] as? String {
                parts.append(text)
            } else if let type = block["type"] as? String, type == "image" {
                parts.append("[图片]")
            } else {
                let json = block
                parts.append(String(data: (try? JSONSerialization.data(withJSONObject: json)) ?? Data(), encoding: .utf8) ?? "")
            }
        }
        return parts.joined(separator: "\n")
    }
}
