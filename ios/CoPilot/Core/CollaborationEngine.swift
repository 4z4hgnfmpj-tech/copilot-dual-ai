import Foundation

/// 协同过程事件
enum CollaborationEvent {
    case stageStarted(id: UUID, provider: ProviderID, title: String)
    case delta(id: UUID, text: String)
    case reasoning(id: UUID, text: String)
    case toolEvent(id: UUID, record: ToolEventRecord)
    case citations(id: UUID, urls: [String])
    case stageFinished(id: UUID)
    case failed(id: UUID, message: String)
    case finished(finalID: UUID?)
}

/// 协同引擎：把一个用户问题按模式拆成多个模型阶段，并驱动工具循环。
@MainActor
final class CollaborationEngine {

    private let settings: AppSettings
    private let keyProvider: (ProviderID) -> String
    private let registry: ToolRegistry
    private let approvalProvider: ToolApprovalProviding?

    init(settings: AppSettings,
         keyProvider: @escaping (ProviderID) -> String,
         registry: ToolRegistry,
         approvalProvider: ToolApprovalProviding? = nil) {
        self.settings = settings
        self.keyProvider = keyProvider
        self.registry = registry
        self.approvalProvider = approvalProvider
    }

    func run(prompt: String,
             attachments: [AgentAttachment],
             history: [AgentTurn],
             emit: @escaping (CollaborationEvent) -> Void) async -> [ChatMessage] {
        var produced: [ChatMessage] = []

        switch settings.mode {
        case .single:
            produced = await runSingle(prompt: prompt, attachments: attachments, history: history, emit: emit)
        case .relay:
            produced = await runRelay(prompt: prompt, attachments: attachments, history: history, emit: emit)
        case .parallel:
            produced = await runParallel(prompt: prompt, attachments: attachments, history: history, emit: emit)
        case .critique:
            produced = await runCritique(prompt: prompt, attachments: attachments, history: history, emit: emit)
        }

        let finalID = produced.last(where: { $0.errorText == nil })?.id
        emit(.finished(finalID: finalID))
        return produced
    }

    // MARK: - 单模型

    private func runSingle(prompt: String,
                           attachments: [AgentAttachment],
                           history: [AgentTurn],
                           emit: @escaping (CollaborationEvent) -> Void) async -> [ChatMessage] {
        let provider = settings.draftProvider
        let text = renderTemplate(settings.draftTemplate, ["prompt": prompt])
        let message = await runStage(provider: provider,
                                     title: "\(settings.name(of: provider)) 直答",
                                     promptText: text,
                                     attachments: attachments,
                                     history: history,
                                     emit: emit)
        return [message]
    }

    // MARK: - 接力：A 起草 → B 优化 → (A) 定稿

    private func runRelay(prompt: String,
                          attachments: [AgentAttachment],
                          history: [AgentTurn],
                          emit: @escaping (CollaborationEvent) -> Void) async -> [ChatMessage] {
        var produced: [ChatMessage] = []
        var current = ""

        let draftText = renderTemplate(settings.draftTemplate, ["prompt": prompt])
        let draft = await runStage(provider: settings.draftProvider,
                                   title: "① 起草",
                                   promptText: draftText,
                                   attachments: attachments,
                                   history: history,
                                   emit: emit)
        produced.append(draft)
        current = draft.content

        if settings.relayRounds >= 2 {
            let refineText = renderTemplate(settings.refineTemplate, ["prompt": prompt, "draft": current])
            let refined = await runStage(provider: settings.reviewProvider,
                                         title: "② 接力优化",
                                         promptText: refineText,
                                         attachments: attachments,
                                         history: history,
                                         emit: emit)
            produced.append(refined)
            current = refined.content
        }

        if settings.relayRounds >= 3 {
            let finalText = renderTemplate(settings.finalTemplate, ["prompt": prompt, "draft": current])
            let final = await runStage(provider: settings.draftProvider,
                                       title: "③ 定稿",
                                       promptText: finalText,
                                       attachments: attachments,
                                       history: history,
                                       emit: emit)
            produced.append(final)
        }
        return produced
    }

    // MARK: - 并行双答 + 融合

    private func runParallel(prompt: String,
                             attachments: [AgentAttachment],
                             history: [AgentTurn],
                             emit: @escaping (CollaborationEvent) -> Void) async -> [ChatMessage] {
        let providerA = settings.draftProvider
        let providerB = settings.reviewProvider
        let text = renderTemplate(settings.draftTemplate, ["prompt": prompt])

        async let stageA = runStage(provider: providerA,
                                    title: "独立作答 · \(settings.name(of: providerA))",
                                    promptText: text,
                                    attachments: attachments,
                                    history: history,
                                    emit: emit)
        async let stageB = runStage(provider: providerB,
                                    title: "独立作答 · \(settings.name(of: providerB))",
                                    promptText: text,
                                    attachments: attachments,
                                    history: history,
                                    emit: emit)
        let (resultA, resultB) = await (stageA, stageB)

        var produced: [ChatMessage] = [resultA, resultB]

        let mergeText = renderTemplate(settings.mergeTemplate, [
            "prompt": prompt,
            "answerA": resultA.content,
            "answerB": resultB.content
        ])
        let merged = await runStage(provider: settings.mergeProvider,
                                    title: "融合定稿",
                                    promptText: mergeText,
                                    attachments: attachments,
                                    history: history,
                                    emit: emit)
        produced.append(merged)
        return produced
    }

    // MARK: - 互评：A 作答 → B 挑错并改写 → (融合) 定稿

    private func runCritique(prompt: String,
                             attachments: [AgentAttachment],
                             history: [AgentTurn],
                             emit: @escaping (CollaborationEvent) -> Void) async -> [ChatMessage] {
        var produced: [ChatMessage] = []

        let draftText = renderTemplate(settings.draftTemplate, ["prompt": prompt])
        let draft = await runStage(provider: settings.draftProvider,
                                   title: "① 回答",
                                   promptText: draftText,
                                   attachments: attachments,
                                   history: history,
                                   emit: emit)
        produced.append(draft)

        var current = draft.content
        let critiqueText = renderTemplate(settings.critiqueTemplate, ["prompt": prompt, "draft": current])
        let critique = await runStage(provider: settings.reviewProvider,
                                      title: "② 评审并改进",
                                      promptText: critiqueText,
                                      attachments: attachments,
                                      history: history,
                                      emit: emit)
        produced.append(critique)
        current = critique.content

        if settings.relayRounds >= 3 {
            let finalText = renderTemplate(settings.finalTemplate, ["prompt": prompt, "draft": current])
            let final = await runStage(provider: settings.mergeProvider,
                                       title: "③ 定稿",
                                       promptText: finalText,
                                       attachments: attachments,
                                       history: history,
                                       emit: emit)
            produced.append(final)
        }
        return produced
    }

    // MARK: - 单阶段执行（含工具循环）

    private func runStage(provider: ProviderID,
                          title: String,
                          promptText: String,
                          attachments: [AgentAttachment],
                          history: [AgentTurn],
                          emit: @escaping (CollaborationEvent) -> Void) async -> ChatMessage {
        let id = UUID()
        let config = settings.config(for: provider)
        let key = keyProvider(provider)

        guard !key.isEmpty else {
            let message = "\(config.name) 的 API Key 未配置，去「设置」里填一下"
            emit(.failed(id: id, message: message))
            return ChatMessage(id: id, role: .assistant, provider: provider, stageTitle: title, content: "", errorText: message)
        }

        emit(.stageStarted(id: id, provider: provider, title: title))

        let backend = makeBackend(provider: provider, config: config, key: key)
        var tools = registry.tools(localEnabled: settings.localToolsEnabled,
                                   mcpEnabled: settings.mcpEnabled,
                                   servers: settings.mcpServers)
        if !settings.toolApprovalRequired {
            tools = tools.map { spec in
                var copy = spec
                copy.requiresApproval = false
                return copy
            }
        }
        let runner = AgentRunner(registry: registry, approvalProvider: approvalProvider)

        var content = ""
        var reasoning = ""
        var citations: [String] = []
        var toolEvents: [ToolEventRecord] = []

        let outcome = await runner.run(prompt: promptText,
                                       attachments: attachments,
                                       history: history,
                                       tools: tools,
                                       backend: backend) { event in
            switch event {
            case .text(let piece):
                content += piece
                emit(.delta(id: id, text: piece))
            case .reasoning(let piece):
                reasoning += piece
                emit(.reasoning(id: id, text: piece))
            case .citations(let urls):
                citations.append(contentsOf: urls)
                emit(.citations(id: id, urls: urls))
            case .toolCallRequested(let call):
                let record = ToolEventRecord(id: call.id, name: call.name, argumentsJSON: call.argumentsJSON)
                toolEvents.append(record)
                emit(.toolEvent(id: id, record: record))
            case .toolResult(let payload):
                let record = ToolEventRecord(id: payload.id,
                                             name: payload.name,
                                             argumentsJSON: "",
                                             result: payload.content,
                                             isError: payload.isError)
                if let index = toolEvents.firstIndex(where: { $0.id == payload.id }) {
                    toolEvents[index] = record
                } else {
                    toolEvents.append(record)
                }
                emit(.toolEvent(id: id, record: record))
            case .finished:
                break
            }
        }

        if let error = outcome.error {
            emit(.failed(id: id, message: error))
            return ChatMessage(id: id,
                               role: .assistant,
                               provider: provider,
                               stageTitle: title,
                               content: content,
                               reasoning: reasoning.isEmpty ? nil : reasoning,
                               errorText: error,
                               toolEvents: toolEvents,
                               citations: citations)
        }

        emit(.stageFinished(id: id))
        return ChatMessage(id: id,
                           role: .assistant,
                           provider: provider,
                           stageTitle: title,
                           content: content,
                           reasoning: reasoning.isEmpty ? nil : reasoning,
                           toolEvents: toolEvents,
                           citations: citations)
    }

    // MARK: - 后端选择

    private func makeBackend(provider: ProviderID, config: ProviderConfig, key: String) -> ChatBackend {
        // MiniMax 的内置联网搜索走 Anthropic Messages 协议（服务端工具）
        if provider == .minimax && settings.miniMaxWebSearch {
            return AnthropicBackend(config: config,
                                    apiKey: key,
                                    systemPrompt: settings.systemPrompt,
                                    serverTools: ["web_search_20250305"])
        }
        // DeepSeek 的内置联网搜索只在 deepseek-flash 系列可用
        var serverTools: [String] = []
        if provider == .deepseek,
           settings.deepSeekWebSearch,
           ProviderID.supportsServerSearch(model: config.model) {
            serverTools = ["deepseek_web_search", "deepseek_read_url"]
        }
        return OpenAIBackend(config: config,
                             apiKey: key,
                             systemPrompt: settings.systemPrompt,
                             serverTools: serverTools)
    }
}
