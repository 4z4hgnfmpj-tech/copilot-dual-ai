import Foundation

/// 协同过程事件
enum CollaborationEvent {
    case stageStarted(id: UUID, provider: ProviderID, title: String)
    case delta(id: UUID, text: String)
    case reasoning(id: UUID, text: String)
    case stageFinished(id: UUID)
    case failed(id: UUID, message: String)
    case finished(finalID: UUID?)
}

/// 协同引擎：把一个用户问题按模式拆成多个模型阶段。
@MainActor
final class CollaborationEngine {

    private let settings: AppSettings
    private let keyProvider: (ProviderID) -> String

    init(settings: AppSettings, keyProvider: @escaping (ProviderID) -> String) {
        self.settings = settings
        self.keyProvider = keyProvider
    }

    func run(prompt: String,
             history: [ChatCompletionMessage],
             emit: @escaping (CollaborationEvent) -> Void) async -> [ChatMessage] {
        var produced: [ChatMessage] = []

        switch settings.mode {
        case .single:
            produced = await runSingle(prompt: prompt, history: history, emit: emit)
        case .relay:
            produced = await runRelay(prompt: prompt, history: history, emit: emit)
        case .parallel:
            produced = await runParallel(prompt: prompt, history: history, emit: emit)
        case .critique:
            produced = await runCritique(prompt: prompt, history: history, emit: emit)
        }

        let finalID = produced.last(where: { $0.errorText == nil })?.id
        emit(.finished(finalID: finalID))
        return produced
    }

    // MARK: - 单模型

    private func runSingle(prompt: String,
                           history: [ChatCompletionMessage],
                           emit: @escaping (CollaborationEvent) -> Void) async -> [ChatMessage] {
        let provider = settings.draftProvider
        let name = settings.name(of: provider)
        let messages = baseMessages(history: history) + [
            ChatCompletionMessage(role: "user", content: renderTemplate(settings.draftTemplate, ["prompt": prompt]))
        ]
        let result = await runStage(provider: provider,
                                   title: "\(name) 直答",
                                   messages: messages,
                                   emit: emit)
        return [result]
    }

    // MARK: - 接力：A 起草 → B 优化 → (A/B) 定稿

    private func runRelay(prompt: String,
                          history: [ChatCompletionMessage],
                          emit: @escaping (CollaborationEvent) -> Void) async -> [ChatMessage] {
        var produced: [ChatMessage] = []
        let draftProvider = settings.draftProvider
        let reviewProvider = settings.reviewProvider

        var current = ""
        var draftMessages = baseMessages(history: history) + [
            ChatCompletionMessage(role: "user", content: renderTemplate(settings.draftTemplate, ["prompt": prompt]))
        ]
        let draft = await runStage(provider: draftProvider,
                                   title: "① 起草",
                                   messages: draftMessages,
                                   emit: emit)
        produced.append(draft)
        current = draft.content

        if settings.relayRounds >= 2 {
            let refineMessages = baseMessages(history: history) + [
                ChatCompletionMessage(role: "user", content: renderTemplate(settings.refineTemplate, ["prompt": prompt, "draft": current]))
            ]
            let refined = await runStage(provider: reviewProvider,
                                         title: "② 接力优化",
                                         messages: refineMessages,
                                         emit: emit)
            produced.append(refined)
            current = refined.content
        }

        if settings.relayRounds >= 3 {
            let finalMessages = baseMessages(history: history) + [
                ChatCompletionMessage(role: "user", content: renderTemplate(settings.finalTemplate, ["prompt": prompt, "draft": current]))
            ]
            let final = await runStage(provider: draftProvider,
                                       title: "③ 定稿",
                                       messages: finalMessages,
                                       emit: emit)
            produced.append(final)
        }

        return produced
    }

    // MARK: - 并行双答 + 融合

    private func runParallel(prompt: String,
                             history: [ChatCompletionMessage],
                             emit: @escaping (CollaborationEvent) -> Void) async -> [ChatMessage] {
        let providerA = settings.draftProvider
        let providerB = settings.reviewProvider
        let messagesA = baseMessages(history: history) + [
            ChatCompletionMessage(role: "user", content: renderTemplate(settings.draftTemplate, ["prompt": prompt]))
        ]
        let messagesB = baseMessages(history: history) + [
            ChatCompletionMessage(role: "user", content: renderTemplate(settings.draftTemplate, ["prompt": prompt]))
        ]

        async let stageA = runStage(provider: providerA,
                                    title: "独立作答 · \(settings.name(of: providerA))",
                                    messages: messagesA,
                                    emit: emit)
        async let stageB = runStage(provider: providerB,
                                    title: "独立作答 · \(settings.name(of: providerB))",
                                    messages: messagesB,
                                    emit: emit)
        let (resultA, resultB) = await (stageA, stageB)

        var produced: [ChatMessage] = []
        produced.append(resultA)
        produced.append(resultB)

        let mergeMessages = baseMessages(history: history) + [
            ChatCompletionMessage(role: "user", content: renderTemplate(settings.mergeTemplate, [
                "prompt": prompt,
                "answerA": resultA.content,
                "answerB": resultB.content
            ]))
        ]
        let merged = await runStage(provider: settings.mergeProvider,
                                    title: "融合定稿",
                                    messages: mergeMessages,
                                    emit: emit)
        produced.append(merged)
        return produced
    }

    // MARK: - 互评：A 作答 → B 挑错改写 → (可选) 定稿

    private func runCritique(prompt: String,
                             history: [ChatCompletionMessage],
                             emit: @escaping (CollaborationEvent) -> Void) async -> [ChatMessage] {
        var produced: [ChatMessage] = []

        let draftMessages = baseMessages(history: history) + [
            ChatCompletionMessage(role: "user", content: renderTemplate(settings.draftTemplate, ["prompt": prompt]))
        ]
        let draft = await runStage(provider: settings.draftProvider,
                                   title: "① 回答",
                                   messages: draftMessages,
                                   emit: emit)
        produced.append(draft)

        var current = draft.content
        let critiqueMessages = baseMessages(history: history) + [
            ChatCompletionMessage(role: "user", content: renderTemplate(settings.critiqueTemplate, ["prompt": prompt, "draft": current]))
        ]
        let critique = await runStage(provider: settings.reviewProvider,
                                      title: "② 评审并改进",
                                      messages: critiqueMessages,
                                      emit: emit)
        produced.append(critique)
        current = critique.content

        if settings.relayRounds >= 3 {
            let finalMessages = baseMessages(history: history) + [
                ChatCompletionMessage(role: "user", content: renderTemplate(settings.finalTemplate, ["prompt": prompt, "draft": current]))
            ]
            let final = await runStage(provider: settings.mergeProvider,
                                       title: "③ 定稿",
                                       messages: finalMessages,
                                       emit: emit)
            produced.append(final)
        }
        return produced
    }

    // MARK: - 单阶段执行

    private func runStage(provider: ProviderID,
                          title: String,
                          messages: [ChatCompletionMessage],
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

        var content = ""
        var reasoning = ""
        let request = ProviderRequest(config: config, apiKey: key, messages: messages, stream: true)

        do {
            let text = try await APIClient.stream(request: request,
                                                  onDelta: { delta in
                                                      content += delta
                                                      emit(.delta(id: id, text: delta))
                                                  },
                                                  onReasoning: { part in
                                                      reasoning += part
                                                      emit(.reasoning(id: id, text: part))
                                                  })
            content = text
            emit(.stageFinished(id: id))
            return ChatMessage(id: id,
                               role: .assistant,
                               provider: provider,
                               stageTitle: title,
                               content: content,
                               reasoning: reasoning.isEmpty ? nil : reasoning)
        } catch {
            let text = (error as? APIError)?.message ?? error.localizedDescription
            emit(.failed(id: id, message: text))
            return ChatMessage(id: id,
                               role: .assistant,
                               provider: provider,
                               stageTitle: title,
                               content: content,
                               reasoning: reasoning.isEmpty ? nil : reasoning,
                               errorText: text)
        }
    }

    // MARK: - 上下文

    private func baseMessages(history: [ChatCompletionMessage]) -> [ChatCompletionMessage] {
        var messages: [ChatCompletionMessage] = []
        let system = settings.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !system.isEmpty {
            messages.append(ChatCompletionMessage(role: "system", content: system))
        }
        messages.append(contentsOf: history)
        return messages
    }
}
