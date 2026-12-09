import Foundation

// MARK: - 供应商

enum ProviderID: String, Codable, CaseIterable, Identifiable, Hashable {
    case deepseek
    case minimax

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .deepseek: return "DeepSeek"
        case .minimax: return "MiniMax"
        }
    }

    /// DeepSeek 与 MiniMax 的默认接入地址（国内站 / 国际站）
    static func defaultBaseURL(for provider: ProviderID, region: String) -> String {
        switch provider {
        case .deepseek:
            return "https://api.deepseek.com/v1"
        case .minimax:
            return region == "global" ? "https://api.minimax.io/v1" : "https://api.minimaxi.com/v1"
        }
    }

    static func defaultModel(for provider: ProviderID) -> String {
        switch provider {
        case .deepseek: return "deepseek-v4-flash"
        case .minimax: return "MiniMax-M4"
        }
    }
}

// MARK: - 协同模式

enum CollaborationMode: String, Codable, CaseIterable, Identifiable, Hashable {
    case single
    case relay
    case parallel
    case critique

    var id: String { rawValue }

    var title: String {
        switch self {
        case .single: return "单模型"
        case .relay: return "接力优化"
        case .parallel: return "并行双答"
        case .critique: return "互评改进"
        }
    }

    var detail: String {
        switch self {
        case .single: return "一个模型直接回答，最快最省"
        case .relay: return "A 起草 → B 优化 → A 定稿"
        case .parallel: return "两个模型同时作答，再融合成一份"
        case .critique: return "A 作答 → B 挑错并改写"
        }
    }

    var symbol: String {
        switch self {
        case .single: return "person.fill"
        case .relay: return "arrow.triangle.2.circlepath"
        case .parallel: return "arrow.left.and.right"
        case .critique: return "text.bubble.fill"
        }
    }
}

// MARK: - 供应商配置

struct ProviderConfig: Codable, Equatable, Identifiable {
    var id: ProviderID
    var name: String
    var baseURL: String
    var model: String
    var temperature: Double
    var maxTokens: Int
    /// MiniMax 思考深度："" / low / medium / high / xhigh / max
    var reasoningEffort: String
    /// DeepSeek 思考模式开关（MiniMax 不支持关闭思考，此项仅对 DeepSeek 生效）
    var thinkingEnabled: Bool
    var timeoutSeconds: Int
    /// MiniMax 区域：cn / global
    var region: String

    static let deepseekPreset = ProviderConfig(
        id: .deepseek,
        name: "DeepSeek",
        baseURL: "https://api.deepseek.com/v1",
        model: "deepseek-v4-flash",
        temperature: 0.7,
        maxTokens: 4096,
        reasoningEffort: "",
        thinkingEnabled: false,
        timeoutSeconds: 120,
        region: "cn"
    )

    static let minimaxPreset = ProviderConfig(
        id: .minimax,
        name: "MiniMax",
        baseURL: "https://api.minimaxi.com/v1",
        model: "MiniMax-M4",
        temperature: 0.7,
        maxTokens: 4096,
        reasoningEffort: "medium",
        thinkingEnabled: true,
        timeoutSeconds: 180,
        region: "cn"
    )

    func config(withBaseURL url: String) -> ProviderConfig {
        var copy = self
        copy.baseURL = url
        return copy
    }
}

// MARK: - 消息

enum MessageRole: String, Codable {
    case system
    case user
    case assistant
}

struct ChatMessage: Codable, Identifiable, Equatable {
    var id: UUID
    var role: MessageRole
    var provider: ProviderID?
    var stageTitle: String?
    var content: String
    var reasoning: String?
    var isStreaming: Bool
    var errorText: String?
    var createdAt: Date

    init(id: UUID = UUID(),
         role: MessageRole,
         provider: ProviderID? = nil,
         stageTitle: String? = nil,
         content: String = "",
         reasoning: String? = nil,
         isStreaming: Bool = false,
         errorText: String? = nil,
         createdAt: Date = Date()) {
        self.id = id
        self.role = role
        self.provider = provider
        self.stageTitle = stageTitle
        self.content = content
        self.reasoning = reasoning
        self.isStreaming = isStreaming
        self.errorText = errorText
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case id, role, provider, stageTitle, content, reasoning, isStreaming, errorText, createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        role = try c.decodeIfPresent(MessageRole.self, forKey: .role) ?? .assistant
        provider = try c.decodeIfPresent(ProviderID.self, forKey: .provider)
        stageTitle = try c.decodeIfPresent(String.self, forKey: .stageTitle)
        content = try c.decodeIfPresent(String.self, forKey: .content) ?? ""
        reasoning = try c.decodeIfPresent(String.self, forKey: .reasoning)
        isStreaming = try c.decodeIfPresent(Bool.self, forKey: .isStreaming) ?? false
        errorText = try c.decodeIfPresent(String.self, forKey: .errorText)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }
}

// MARK: - 一轮问答

struct Turn: Codable, Identifiable, Equatable {
    var id: UUID
    var mode: CollaborationMode
    var prompt: String
    var messages: [ChatMessage]
    var finalMessageID: UUID?
    var createdAt: Date

    init(id: UUID = UUID(),
         mode: CollaborationMode,
         prompt: String,
         messages: [ChatMessage] = [],
         finalMessageID: UUID? = nil,
         createdAt: Date = Date()) {
        self.id = id
        self.mode = mode
        self.prompt = prompt
        self.messages = messages
        self.finalMessageID = finalMessageID
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case id, mode, prompt, messages, finalMessageID, createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        mode = try c.decodeIfPresent(CollaborationMode.self, forKey: .mode) ?? .single
        prompt = try c.decodeIfPresent(String.self, forKey: .prompt) ?? ""
        messages = try c.decodeIfPresent([ChatMessage].self, forKey: .messages) ?? []
        finalMessageID = try c.decodeIfPresent(UUID.self, forKey: .finalMessageID)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }

    var finalMessage: ChatMessage? {
        if let finalMessageID, let m = messages.first(where: { $0.id == finalMessageID }) { return m }
        return messages.last(where: { $0.role == .assistant && $0.errorText == nil })
    }
}

// MARK: - 会话

struct Conversation: Codable, Identifiable, Equatable {
    var id: UUID
    var title: String
    var createdAt: Date
    var updatedAt: Date
    var turns: [Turn]

    init(id: UUID = UUID(),
         title: String = "新对话",
         createdAt: Date = Date(),
         updatedAt: Date = Date(),
         turns: [Turn] = []) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.turns = turns
    }

    enum CodingKeys: String, CodingKey {
        case id, title, createdAt, updatedAt, turns
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "新对话"
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        turns = try c.decodeIfPresent([Turn].self, forKey: .turns) ?? []
    }
}

// MARK: - 全局设置

struct AppSettings: Codable, Equatable {
    var providers: [ProviderConfig]
    var mode: CollaborationMode
    /// 接力 / 互评模式的额外轮数（2 = 起草+优化，3 = 再加一轮定稿）
    var relayRounds: Int
    var draftProvider: ProviderID
    var reviewProvider: ProviderID
    var mergeProvider: ProviderID
    var systemPrompt: String
    var draftTemplate: String
    var refineTemplate: String
    var critiqueTemplate: String
    var mergeTemplate: String
    var finalTemplate: String
    var includeHistory: Bool
    var maxHistoryTurns: Int

    static var preset: AppSettings {
        AppSettings(
            providers: [.deepseekPreset, .minimaxPreset],
            mode: .relay,
            relayRounds: 2,
            draftProvider: .deepseek,
            reviewProvider: .minimax,
            mergeProvider: .minimax,
            systemPrompt: "你是一个严谨、可靠的中文助手。回答具体、可执行，少说空话。",
            draftTemplate: "请回答下面的问题，给出清晰、可执行的结论。\n\n问题：{{prompt}}",
            refineTemplate: "下面是另一个模型对同一问题的初稿。请修正错误、补齐细节、改善结构，直接输出改进后的完整答案，不要写点评。\n\n原问题：{{prompt}}\n\n初稿：\n{{draft}}",
            critiqueTemplate: "下面是模型 A 对问题的回答。请先列出最多 3 条最关键的问题（事实错误、逻辑漏洞、表述不清），然后直接给出改进后的完整答案。\n\n原问题：{{prompt}}\n\nA 的回答：\n{{draft}}",
            mergeTemplate: "下面是两个模型对同一问题的独立回答。请取长补短、去重纠错，输出一份更完整准确的最终答案，不要复述对比过程。\n\n原问题：{{prompt}}\n\n回答 A：\n{{answerA}}\n\n回答 B：\n{{answerB}}",
            finalTemplate: "请在保持事实准确的前提下，把下面的答案打磨成最终版本：保留结构、补齐细节、去掉冗余，直接输出最终答案。\n\n原问题：{{prompt}}\n\n当前答案：\n{{draft}}",
            includeHistory: true,
            maxHistoryTurns: 5
        )
    }

    func config(for provider: ProviderID) -> ProviderConfig {
        providers.first(where: { $0.id == provider }) ?? ProviderConfig.deepseekPreset
    }

    func name(of provider: ProviderID) -> String {
        config(for: provider).name
    }
}

/// 模板变量替换：{{prompt}} {{draft}} {{answerA}} {{answerB}}
func renderTemplate(_ template: String, _ variables: [String: String]) -> String {
    var out = template
    for (key, value) in variables {
        out = out.replacingOccurrences(of: "{{\(key)}}", with: value)
    }
    return out
}
