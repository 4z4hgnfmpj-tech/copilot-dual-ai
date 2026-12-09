import Foundation
import Combine
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// MARK: - 笔记存储

/// App 内的简易笔记库（存 Documents/notes.json）
final class NotesStore {
    struct Note: Codable, Identifiable, Equatable {
        var id: UUID = UUID()
        var title: String
        var content: String
        var createdAt: Date = Date()
    }

    private let fileURL: URL
    private var notes: [Note] = []

    init() {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        fileURL = documents.appendingPathComponent("notes.json")
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([Note].self, from: data) {
            notes = decoded
        }
    }

    func save(_ note: Note) {
        notes.insert(note, at: 0)
        persist()
    }

    func all() -> [Note] { notes }

    func delete(id: UUID) {
        notes.removeAll { $0.id == id }
        persist()
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(notes) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}

// MARK: - 表达式求值器（calculator 工具用）

enum ExpressionError: LocalizedError {
    case invalid(String)
    var errorDescription: String? {
        switch self {
        case .invalid(let message): return "表达式无效：\(message)"
        }
    }
}

struct ExpressionEvaluator {
    private let chars: [Character]
    private var index = 0

    init(_ text: String) {
        chars = Array(text.replacingOccurrences(of: " ", with: ""))
    }

    static func evaluate(_ text: String) throws -> Double {
        var evaluator = ExpressionEvaluator(text)
        let value = try evaluator.parseExpression()
        guard evaluator.index == evaluator.chars.count else {
            throw ExpressionError.invalid("末尾有多余内容")
        }
        return value
    }

    private var current: Character? {
        index < chars.count ? chars[index] : nil
    }

    private mutating func match(_ character: Character) -> Bool {
        guard current == character else { return false }
        index += 1
        return true
    }

    private mutating func parseExpression() throws -> Double {
        var value = try parseTerm()
        while let character = current, character == "+" || character == "-" {
            index += 1
            let rhs = try parseTerm()
            value = character == "+" ? value + rhs : value - rhs
        }
        return value
    }

    private mutating func parseTerm() throws -> Double {
        var value = try parseFactor()
        while let character = current, character == "*" || character == "/" || character == "%" {
            index += 1
            let rhs = try parseFactor()
            if character == "*" {
                value *= rhs
            } else if character == "/" {
                guard rhs != 0 else { throw ExpressionError.invalid("除以 0") }
                value /= rhs
            } else {
                guard rhs != 0 else { throw ExpressionError.invalid("模 0") }
                value = value.truncatingRemainder(dividingBy: rhs)
            }
        }
        return value
    }

    private mutating func parseFactor() throws -> Double {
        var base = try parseUnary()
        if match("^") {
            let exponent = try parseFactor()
            base = pow(base, exponent)
        }
        return base
    }

    private mutating func parseUnary() throws -> Double {
        if match("-") { return -(try parseUnary()) }
        if match("+") { return try parseUnary() }
        return try parsePrimary()
    }

    private mutating func parsePrimary() throws -> Double {
        guard let character = current else {
            throw ExpressionError.invalid("表达式不完整")
        }
        if match("(") {
            let value = try parseExpression()
            guard match(")") else { throw ExpressionError.invalid("括号不匹配") }
            return value
        }
        if character.isLetter {
            var name = ""
            while let letter = current, letter.isLetter {
                name.append(letter)
                index += 1
            }
            switch name.lowercased() {
            case "pi": return .pi
            case "e": return 2.718281828459045
            default: break
            }
            guard match("(") else {
                throw ExpressionError.invalid("未知符号 \(name)")
            }
            var args: [Double] = []
            args.append(try parseExpression())
            while match(",") {
                args.append(try parseExpression())
            }
            guard match(")") else { throw ExpressionError.invalid("括号不匹配") }
            return try apply(name: name.lowercased(), args: args)
        }
        var number = ""
        while let character = current, character.isNumber || character == "." {
            number.append(character)
            index += 1
        }
        if number.isEmpty {
            throw ExpressionError.invalid(" unexpected \(character)")
        }
        guard let value = Double(number) else {
            throw ExpressionError.invalid("无法解析数字 \(number)")
        }
        return value
    }

    private func apply(name: String, args: [Double]) throws -> Double {
        let a = args.first ?? 0
        switch name {
        case "sqrt": return sqrt(a)
        case "abs": return abs(a)
        case "round": return a.rounded()
        case "floor": return a.rounded(.down)
        case "ceil": return a.rounded(.up)
        case "sin": return sin(a)
        case "cos": return cos(a)
        case "tan": return tan(a)
        case "log", "log10": return log10(a)
        case "ln": return log(a)
        case "pow": return pow(a, args.count > 1 ? args[1] : 0)
        case "min": return args.min() ?? a
        case "max": return args.max() ?? a
        default: throw ExpressionError.invalid("未知函数 \(name)")
        }
    }
}

// MARK: - 工具注册表

/// 内置本地工具 + MCP 工具的统一注册与执行
@MainActor
final class ToolRegistry: ObservableObject {
    /// 已连接的 MCP 工具名，界面用来显示当前可用能力
    @Published private(set) var connectedToolNames: [String] = []
    private let notes: NotesStore
    private var mcpClients: [UUID: MCPClient] = [:]
    private var mcpTools: [UUID: [ToolSpec]] = [:]
    /// 工具名 -> (服务器 ID, 服务器上的原始工具名)
    private var mcpOrigins: [String: (serverID: UUID, toolName: String)] = [:]

    init(notes: NotesStore = NotesStore()) {
        self.notes = notes
    }

    // MARK: 内置工具

    var builtinTools: [ToolSpec] {
        [
            ToolSpec(
                name: "calculator",
                description: "计算数学表达式。支持 + - * / % ^ 与括号，以及 sqrt/abs/round/floor/ceil/sin/cos/tan/log/ln/pow/min/max，π 和 e。",
                parameters: [
                    "type": "object",
                    "properties": [
                        "expression": ["type": "string", "description": "要计算的数学表达式，例如 (12+8)*3"]
                    ],
                    "required": ["expression"]
                ],
                origin: .builtin,
                requiresApproval: false
            ),
            ToolSpec(
                name: "read_url",
                description: "抓取一个网页链接并提取正文纯文本。适合在模型无法直接联网时读取指定页面。",
                parameters: [
                    "type": "object",
                    "properties": [
                        "url": ["type": "string", "description": "要读取的 http/https 链接"]
                    ],
                    "required": ["url"]
                ],
                origin: .builtin,
                requiresApproval: true
            ),
            ToolSpec(
                name: "save_note",
                description: "把一段内容保存到 App 内的笔记库。",
                parameters: [
                    "type": "object",
                    "properties": [
                        "title": ["type": "string", "description": "笔记标题"],
                        "content": ["type": "string", "description": "笔记正文"]
                    ],
                    "required": ["title", "content"]
                ],
                origin: .builtin,
                requiresApproval: true
            ),
            ToolSpec(
                name: "list_notes",
                description: "列出 App 笔记库里的所有笔记（标题与开头内容）。",
                parameters: [
                    "type": "object",
                    "properties": [:]
                ],
                origin: .builtin,
                requiresApproval: false
            ),
            ToolSpec(
                name: "current_time",
                description: "获取当前时间（ISO8601）。",
                parameters: [
                    "type": "object",
                    "properties": [:]
                ],
                origin: .builtin,
                requiresApproval: false
            )
        ]
    }

    // MARK: MCP

    func connect(server: MCPServerConfig) async throws -> [ToolSpec] {
        let client = MCPClient(config: server)
        let tools = try await client.listTools()
        mcpClients[server.id] = client
        let specs = tools.map { tool in
            ToolSpec(
                name: "mcp_\(server.name)_\(tool.name)",
                description: "MCP 服务器「\(server.name)」提供的工具：\(tool.name)。\(tool.description)",
                parameters: tool.inputSchema,
                origin: .mcp(serverName: server.name),
                requiresApproval: true
            )
        }
        mcpTools[server.id] = specs
        for (index, tool) in tools.enumerated() {
            mcpOrigins[specs[index].name] = (server.id, tool.name)
        }
        connectedToolNames = Array(mcpOrigins.keys).sorted()
        return specs
    }

    func disconnect(serverID: UUID) {
        mcpClients[serverID] = nil
        mcpTools[serverID] = nil
        for (key, value) in mcpOrigins where value.serverID == serverID {
            mcpOrigins.removeValue(forKey: key)
        }
        connectedToolNames = Array(mcpOrigins.keys).sorted()
    }

    func tools(localEnabled: Bool, mcpEnabled: Bool, servers: [MCPServerConfig]) -> [ToolSpec] {
        var result: [ToolSpec] = []
        if localEnabled {
            result.append(contentsOf: builtinTools)
        }
        if mcpEnabled {
            for server in servers where server.enabled {
                result.append(contentsOf: mcpTools[server.id] ?? [])
            }
        }
        return result
    }

    // MARK: 执行

    func execute(_ call: ToolCallRequest) async throws -> String {
        let arguments = call.arguments
        if call.name == "calculator" {
            guard let expression = arguments["expression"] as? String else {
                throw ExpressionError.invalid("缺少 expression")
            }
            let value = try ExpressionEvaluator.evaluate(expression)
            return String(format: "%g", value)
        }
        if call.name == "read_url" {
            guard let urlString = arguments["url"] as? String,
                  let url = URL(string: urlString),
                  let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" else {
                throw ExpressionError.invalid("url 无效")
            }
            return try await WebTextFetcher.fetch(url: url)
        }
        if call.name == "save_note" {
            let title = (arguments["title"] as? String) ?? "未命名"
            let content = (arguments["content"] as? String) ?? ""
            notes.save(NotesStore.Note(title: title, content: content))
            return "已保存笔记：\(title)"
        }
        if call.name == "list_notes" {
            let all = notes.all()
            if all.isEmpty { return "笔记库是空的" }
            return all.map { "• \($0.title)：\(String($0.content.prefix(80)))" }.joined(separator: "\n")
        }
        if call.name == "current_time" {
            return ISO8601DateFormatter().string(from: Date())
        }
        // MCP 工具
        if let origin = mcpOrigins[call.name],
           let client = mcpClients[origin.serverID] {
            return try await client.callTool(name: origin.toolName, arguments: arguments)
        }
        throw ExpressionError.invalid("未知工具 \(call.name)")
    }
}

// MARK: - 网页正文提取

enum WebTextFetcher {
    static func fetch(url: URL, limit: Int = 20000) async throws -> String {
        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) CoPilot/1.1", forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 30
        let (data, response) = try await URLSession.shared.data(for: request)
        let http = response as? HTTPURLResponse
        guard let http, (200..<300).contains(http.statusCode) else {
            throw ExpressionError.invalid("HTTP \(http?.statusCode ?? 0)")
        }
        var html = String(decoding: data, as: UTF8.self)
        html = remove(pattern: "<script[^>]*>.*?</script>", from: html, options: [.caseInsensitive, .dotMatchesLineSeparators])
        html = remove(pattern: "<style[^>]*>.*?</style>", from: html, options: [.caseInsensitive, .dotMatchesLineSeparators])
        html = remove(pattern: "<!--.*?-->", from: html, options: [.dotMatchesLineSeparators])
        var text = remove(pattern: "<[^>]+>", from: html, options: [])
        text = decodeEntities(text)
        text = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        if text.count > limit {
            text = String(text.prefix(limit)) + "\n…（内容已截断）"
        }
        if text.isEmpty { throw ExpressionError.invalid("页面没有可提取的正文") }
        return text
    }

    private static func remove(pattern: String, from text: String, options: NSRegularExpression.Options) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: " ")
    }

    private static func decodeEntities(_ text: String) -> String {
        var result = text
        let map = [
            "&nbsp;": " ", "&amp;": "&", "&lt;": "<", "&gt;": ">",
            "&quot;": "\"", "&#39;": "'", "&apos;": "'", "&mdash;": "—", "&ndash;": "–"
        ]
        for (entity, replacement) in map {
            result = result.replacingOccurrences(of: entity, with: replacement, options: .caseInsensitive)
        }
        return result
    }
}
