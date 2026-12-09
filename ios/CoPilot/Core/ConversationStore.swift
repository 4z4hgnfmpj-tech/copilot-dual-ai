import Foundation
import Combine

/// 会话存储：本地 JSON 文件，落盘即用，无需账号。
final class ConversationStore: ObservableObject {
    @Published private(set) var conversations: [Conversation] = []
    @Published var currentID: UUID?

    private let fileManager = FileManager.default
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    init() {
        load()
        if conversations.isEmpty {
            let conversation = Conversation()
            conversations = [conversation]
            currentID = conversation.id
            save()
        } else {
            currentID = conversations.first?.id
        }
    }

    var current: Conversation? {
        guard let currentID else { return conversations.first }
        return conversations.first(where: { $0.id == currentID }) ?? conversations.first
    }

    var currentTurns: [Turn] {
        current?.turns ?? []
    }

    func newConversation() {
        let conversation = Conversation()
        conversations.insert(conversation, at: 0)
        currentID = conversation.id
        save()
    }

    func select(_ conversation: Conversation) {
        currentID = conversation.id
    }

    func delete(_ conversation: Conversation) {
        conversations.removeAll { $0.id == conversation.id }
        if conversations.isEmpty {
            let conversation = Conversation()
            conversations = [conversation]
            currentID = conversation.id
        } else if currentID == conversation.id {
            currentID = conversations.first?.id
        }
        save()
    }

    func rename(_ conversation: Conversation, to title: String) {
        guard let index = conversations.firstIndex(where: { $0.id == conversation.id }) else { return }
        conversations[index].title = title
        conversations[index].updatedAt = Date()
        save()
    }

    func beginTurn(prompt: String, mode: CollaborationMode) -> Turn {
        let turn = Turn(mode: mode, prompt: prompt)
        guard let conversationID = currentID else { return turn }
        guard let index = conversations.firstIndex(where: { $0.id == conversationID }) else { return turn }
        conversations[index].turns.append(turn)
        conversations[index].updatedAt = Date()
        if conversations[index].title == "新对话" {
            conversations[index].title = prompt
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .prefix(24)
                .description
        }
        save()
        return turn
    }

    func append(message: ChatMessage, to turnID: UUID) {
        mutateTurn(turnID) { turn in
            turn.messages.append(message)
        }
    }

    func append(delta: String, reasoning: String, to messageID: UUID, turnID: UUID) {
        mutateTurn(turnID, persist: false) { turn in
            guard let index = turn.messages.firstIndex(where: { $0.id == messageID }) else { return }
            turn.messages[index].content += delta
            if !reasoning.isEmpty {
                turn.messages[index].reasoning = (turn.messages[index].reasoning ?? "") + reasoning
            }
        }
    }

    func markFinished(messageID: UUID, turnID: UUID, error: String?) {
        mutateTurn(turnID) { turn in
            guard let index = turn.messages.firstIndex(where: { $0.id == messageID }) else { return }
            turn.messages[index].isStreaming = false
            turn.messages[index].errorText = error
        }
    }

    /// 更新（新增或覆盖）一条工具调用记录
    func upsertToolEvent(_ record: ToolEventRecord, messageID: UUID, turnID: UUID) {
        mutateTurn(turnID, persist: false) { turn in
            guard let index = turn.messages.firstIndex(where: { $0.id == messageID }) else { return }
            if let existing = turn.messages[index].toolEvents.firstIndex(where: { $0.id == record.id }) {
                turn.messages[index].toolEvents[existing] = record
            } else {
                turn.messages[index].toolEvents.append(record)
            }
        }
    }

    /// 追加引用链接
    func appendCitations(_ urls: [String], messageID: UUID, turnID: UUID) {
        mutateTurn(turnID, persist: false) { turn in
            guard let index = turn.messages.firstIndex(where: { $0.id == messageID }) else { return }
            for url in urls where !turn.messages[index].citations.contains(url) {
                turn.messages[index].citations.append(url)
            }
        }
    }

    func setFinal(messageID: UUID, turnID: UUID) {
        mutateTurn(turnID) { turn in
            turn.finalMessageID = messageID
        }
    }

    func setMode(_ mode: CollaborationMode, for turnID: UUID) {
        mutateTurn(turnID) { turn in
            turn.mode = mode
        }
    }

    private func mutateTurn(_ turnID: UUID, persist: Bool = true, _ block: (inout Turn) -> Void) {
        guard let conversationID = currentID,
              let conversationIndex = conversations.firstIndex(where: { $0.id == conversationID }),
              let turnIndex = conversations[conversationIndex].turns.firstIndex(where: { $0.id == turnID }) else { return }
        block(&conversations[conversationIndex].turns[turnIndex])
        conversations[conversationIndex].updatedAt = Date()
        if persist { save() }
    }

    private var fileURL: URL {
        let documents = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documents.appendingPathComponent("conversations.json")
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? decoder.decode([Conversation].self, from: data) else { return }
        conversations = decoded
    }

    private func save() {
        guard let data = try? encoder.encode(conversations) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
