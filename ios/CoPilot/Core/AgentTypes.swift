import Foundation

// MARK: - 工具规格

/// 一个可被模型调用的工具（客户端执行型）。
/// 服务端执行型工具（DeepSeek web_search / MiniMax web_search）不走这里，它们在请求体里声明。
struct ToolSpec: Identifiable, Equatable {
    enum Origin: Equatable {
        case builtin
        case mcp(serverName: String)
    }

    var id: String { name }
    var name: String
    var description: String
    /// JSON Schema 描述参数
    var parameters: [String: Any]
    var origin: Origin
    /// 是否需要用户确认后才执行
    var requiresApproval: Bool

    /// parameters 是 [String: Any]，无法自动合成 Equatable，这里只按名字比较
    static func == (lhs: ToolSpec, rhs: ToolSpec) -> Bool {
        lhs.name == rhs.name && lhs.origin == rhs.origin
    }

    /// 转成 OpenAI function 工具格式
    func openAIFunction() -> [String: Any] {
        [
            "type": "function",
            "function": [
                "name": name,
                "description": description,
                "parameters": parameters
            ]
        ]
    }

    /// 转成 Anthropic 工具格式
    func anthropicTool() -> [String: Any] {
        [
            "name": name,
            "description": description,
            "input_schema": parameters
        ]
    }
}

// MARK: - 对话轮次（统一表示，屏蔽两家协议差异）

enum AgentRole: String {
    case user
    case assistant
    case tool
}

/// 附件（图片 / 文本文件）
struct AgentAttachment: Identifiable, Equatable {
    var id: UUID = UUID()
    var name: String
    var mimeType: String
    /// base64 编码的内容
    var base64: String
    /// 纯文本内容（文本类文件直接内联）
    var text: String?

    var isImage: Bool { mimeType.hasPrefix("image/") }
}

struct ToolCallRequest: Equatable {
    var id: String
    var name: String
    /// JSON 字符串形式的参数
    var argumentsJSON: String

    var arguments: [String: Any] {
        guard let data = argumentsJSON.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        return object
    }
}

struct ToolResultPayload: Equatable {
    var id: String
    var name: String
    var content: String
    var isError: Bool
}

/// 统一的一轮对话
struct AgentTurn: Equatable {
    var role: AgentRole
    var text: String = ""
    var attachments: [AgentAttachment] = []
    var toolCalls: [ToolCallRequest] = []
    var toolResults: [ToolResultPayload] = []
    var citations: [String] = []
}

// MARK: - 事件流（给 UI 用）

enum AgentEvent {
    case text(String)
    case reasoning(String)
    case citations([String])
    case toolCallRequested(ToolCallRequest)
    case toolResult(ToolResultPayload)
    case finished
}

// MARK: - 后端返回

struct AgentTurnResult {
    var text: String = ""
    var reasoning: String = ""
    var toolCalls: [ToolCallRequest] = []
    var citations: [String] = []
}

// MARK: - 后端抽象

protocol ChatBackend {
    /// 发起一轮对话。文本增量通过 emit 实时吐出，返回值是本轮的汇总。
    func runOnce(history: [AgentTurn],
                 tools: [ToolSpec],
                 emit: @escaping (AgentEvent) -> Void) async throws -> AgentTurnResult
}

// MARK: - 工具执行

/// 工具执行器接口
@MainActor
protocol ToolExecuting: AnyObject {
    /// 返回 nil 表示用户拒绝
    func execute(_ call: ToolCallRequest) async -> ToolResultPayload?
}
