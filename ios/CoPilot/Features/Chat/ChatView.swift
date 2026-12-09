import SwiftUI

struct ChatView: View {
    @EnvironmentObject private var conversationStore: ConversationStore
    @EnvironmentObject private var settingsStore: SettingsStore

    @State private var input: String = ""
    @FocusState private var inputFocused: Bool
    @State private var isRunning: Bool = false
    @State private var showSettings: Bool = false
    @State private var showHistory: Bool = false
    @State private var currentTask: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                transcript
                Divider()
                composer
            }
            .navigationTitle(conversationStore.current?.title ?? "协同助手")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbarContent }
            .sheet(isPresented: $showSettings) {
                SettingsView()
                    .environmentObject(settingsStore)
            }
            .sheet(isPresented: $showHistory) {
                HistoryView()
                    .environmentObject(conversationStore)
            }
        }
    }

    // MARK: - 消息区

    private var transcript: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                if conversationStore.currentTurns.isEmpty {
                    welcome
                }
                ForEach(conversationStore.currentTurns) { turn in
                    TurnView(turn: turn)
                }
                Color.clear.frame(height: 8).id("bottom")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .scrollDismissesKeyboard(.interactively)
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("双模型协同助手")
                .font(.title2.bold())
            Text("DeepSeek 与 MiniMax 一起工作：可以接力优化、并行双答后融合，或者互相挑错再改写。")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 8) {
                ForEach(CollaborationMode.allCases) { mode in
                    Button {
                        settingsStore.settings.mode = mode
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: mode.symbol)
                                .frame(width: 26)
                                .foregroundStyle(mode == settingsStore.settings.mode ? Color.accentColor : Color.secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(mode.title).font(.subheadline.weight(.semibold))
                                Text(mode.detail).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if mode == settingsStore.settings.mode {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor)
                            }
                        }
                        .padding(12)
                        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                }
            }

            if !settingsStore.hasKey(for: .deepseek) || !settingsStore.hasKey(for: .minimax) {
                Label("还没有填 API Key，点右上角齿轮去设置", systemImage: "key.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        }
        .padding(.vertical, 8)
    }

    // MARK: - 输入区

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField("输入你的问题…", text: $input, axis: .vertical)
                .lineLimit(1...6)
                .focused($inputFocused)
                .textFieldStyle(.plain)
                .font(.body)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18))
                .disabled(isRunning)

            Button {
                if isRunning {
                    currentTask?.cancel()
                    isRunning = false
                } else {
                    send()
                }
            } label: {
                Image(systemName: isRunning ? "stop.circle.fill" : "arrow.up.circle.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(isRunning ? Color.red : Color.accentColor)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(.bar)
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .keyboard) {
            Spacer()
            Button {
                inputFocused = false
            } label: {
                Image(systemName: "keyboard.chevron.compact.down")
            }
        }
        ToolbarItem(placement: .navigationBarLeading) {
            Button {
                showHistory = true
            } label: {
                Image(systemName: "list.bullet")
            }
            .accessibilityLabel("历史对话")
        }
        ToolbarItem(placement: .navigationBarTrailing) {
            Menu {
                Picker("协同模式", selection: $settingsStore.settings.mode) {
                    ForEach(CollaborationMode.allCases) { mode in
                        Label(mode.title, systemImage: mode.symbol).tag(mode)
                    }
                }
                Button {
                    conversationStore.newConversation()
                } label: {
                    Label("新建对话", systemImage: "square.and.pencil")
                }
                Button {
                    showSettings = true
                } label: {
                    Label("设置", systemImage: "gearshape")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }
    }

    // MARK: - 发送与协同

    private func send() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isRunning else { return }
        input = ""
        isRunning = true
        inputFocused = false

        let mode = settingsStore.settings.mode
        let turn = conversationStore.beginTurn(prompt: text, mode: mode)
        let history = buildHistory(excluding: turn.id)
        let engine = CollaborationEngine(settings: settingsStore.settings) { provider in
            settingsStore.apiKey(for: provider)
        }

        currentTask = Task { @MainActor in
            await engine.run(prompt: text, history: history) { event in
                handle(event, turnID: turn.id)
            }
            isRunning = false
        }
    }

    private func handle(_ event: CollaborationEvent, turnID: UUID) {
        switch event {
        case .stageStarted(let id, let provider, let title):
            conversationStore.append(
                message: ChatMessage(id: id, role: .assistant, provider: provider, stageTitle: title, content: "", isStreaming: true),
                to: turnID
            )
        case .delta(let id, let text):
            conversationStore.append(delta: text, reasoning: "", to: id, turnID: turnID)
        case .reasoning(let id, let text):
            conversationStore.append(delta: "", reasoning: text, to: id, turnID: turnID)
        case .stageFinished(let id):
            conversationStore.markFinished(messageID: id, turnID: turnID, error: nil)
        case .failed(let id, let message):
            conversationStore.markFinished(messageID: id, turnID: turnID, error: message)
        case .finished(let finalID):
            if let finalID {
                conversationStore.setFinal(messageID: finalID, turnID: turnID)
            }
        }
    }

    private func buildHistory(excluding turnID: UUID) -> [ChatCompletionMessage] {
        let settings = settingsStore.settings
        guard settings.includeHistory else { return [] }
        let turns = conversationStore.currentTurns.filter { $0.id != turnID }
        let recent = Array(turns.suffix(settings.maxHistoryTurns))
        var history: [ChatCompletionMessage] = []
        for turn in recent {
            history.append(ChatCompletionMessage(role: "user", content: turn.prompt))
            if let final = turn.finalMessage, !final.content.isEmpty {
                history.append(ChatCompletionMessage(role: "assistant", content: final.content))
            }
        }
        return history
    }
}
