import SwiftUI

struct ChatView: View {
    @EnvironmentObject private var conversationStore: ConversationStore
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var toolRegistry: ToolRegistry

    @StateObject private var approvalCenter = ToolApprovalCenter()
    @State private var input: String = ""
    @FocusState private var inputFocused: Bool
    @State private var isRunning: Bool = false
    @State private var showSettings: Bool = false
    @State private var showHistory: Bool = false
    @State private var showImagePicker: Bool = false
    @State private var showFilePicker: Bool = false
    @State private var attachments: [AgentAttachment] = []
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
                    .environmentObject(toolRegistry)
            }
            .sheet(isPresented: $showHistory) {
                HistoryView()
                    .environmentObject(conversationStore)
            }
            .sheet(item: $approvalCenter.pending) { request in
                ToolApprovalSheet(request: request) { allowed in
                    approvalCenter.resolve(allowed)
                }
            }
            .sheet(isPresented: $showImagePicker) {
                ImagePicker { provider in
                    Task {
                        let attachment = await AttachmentLoader.imageData(from: provider)
                        if let attachment {
                            await MainActor.run { attachments.append(attachment) }
                        }
                    }
                }
                .ignoresSafeArea()
            }
            .sheet(isPresented: $showFilePicker) {
                FilePicker { url in
                    if let attachment = AttachmentLoader.textFile(from: url) {
                        attachments.append(attachment)
                    }
                }
                .ignoresSafeArea()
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
            Text("DeepSeek 与 MiniMax 一起工作：可以接力优化、并行双答后融合，或者互相挑错再改写。开了联网搜索后，它们还能自己查资料。")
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
        VStack(spacing: 0) {
            if !attachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(attachments) { attachment in
                            attachmentChip(attachment)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                }
            }

            HStack(alignment: .bottom, spacing: 8) {
                Menu {
                    Button {
                        showImagePicker = true
                    } label: {
                        Label("照片", systemImage: "photo")
                    }
                    Button {
                        showFilePicker = true
                    } label: {
                        Label("文本文件", systemImage: "doc.text")
                    }
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(.secondary)
                }
                .disabled(isRunning)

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
        }
        .background(.bar)
    }

    private func attachmentChip(_ attachment: AgentAttachment) -> some View {
        HStack(spacing: 6) {
            Image(systemName: attachment.isImage ? "photo" : "doc.text")
            Text(attachment.name)
                .lineLimit(1)
            Button {
                attachments.removeAll { $0.id == attachment.id }
            } label: {
                Image(systemName: "xmark.circle.fill")
            }
            .buttonStyle(.plain)
        }
        .font(.caption)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color(uiColor: .tertiarySystemBackground), in: Capsule())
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
        guard !text.isEmpty || !attachments.isEmpty, !isRunning else { return }
        let pending = attachments
        input = ""
        attachments = []
        isRunning = true
        inputFocused = false

        let mode = settingsStore.settings.mode
        let turn = conversationStore.beginTurn(prompt: text.isEmpty ? "（请看附件）" : text, mode: mode)
        let history = buildHistory(excluding: turn.id)
        let engine = CollaborationEngine(settings: settingsStore.settings,
                                         keyProvider: { provider in settingsStore.apiKey(for: provider) },
                                         registry: toolRegistry,
                                         approvalProvider: approvalCenter)

        currentTask = Task { @MainActor in
            await engine.run(prompt: text, attachments: pending, history: history) { event in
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
        case .toolEvent(let id, let record):
            conversationStore.upsertToolEvent(record, messageID: id, turnID: turnID)
        case .citations(let id, let urls):
            conversationStore.appendCitations(urls, messageID: id, turnID: turnID)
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

    private func buildHistory(excluding turnID: UUID) -> [AgentTurn] {
        let settings = settingsStore.settings
        guard settings.includeHistory else { return [] }
        let turns = conversationStore.currentTurns.filter { $0.id != turnID }
        let recent = Array(turns.suffix(settings.maxHistoryTurns))
        var history: [AgentTurn] = []
        for turn in recent {
            history.append(AgentTurn(role: .user, text: turn.prompt))
            if let final = turn.finalMessage, !final.content.isEmpty {
                history.append(AgentTurn(role: .assistant, text: final.content))
            }
        }
        return history
    }
}
