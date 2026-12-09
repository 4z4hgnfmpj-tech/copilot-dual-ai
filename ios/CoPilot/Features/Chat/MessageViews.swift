import SwiftUI

/// 一轮问答：用户气泡 + 各阶段模型气泡
struct TurnView: View {
    let turn: Turn

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Spacer(minLength: 40)
                Text(turn.prompt)
                    .font(.body)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 16))
                    .textSelection(.enabled)
            }

            ForEach(turn.messages) { message in
                MessageBubbleView(message: message, isFinal: message.id == turn.finalMessageID)
            }
        }
    }
}

/// 单条模型回复
struct MessageBubbleView: View {
    let message: ChatMessage
    let isFinal: Bool
    @State private var showReasoning = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header

            if let reasoning = message.reasoning, !reasoning.isEmpty {
                DisclosureGroup(isExpanded: $showReasoning) {
                    Text(reasoning)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .padding(.top, 4)
                } label: {
                    Label("思考过程", systemImage: "brain.head.profile")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if !message.toolEvents.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(message.toolEvents) { record in
                        ToolEventView(record: record)
                    }
                }
            }

            if message.content.isEmpty && message.errorText == nil {
                ProgressView().controlSize(.small)
            } else {
                Text(message.content)
                    .font(.body)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if !message.citations.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Label("引用来源", systemImage: "link")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ForEach(message.citations.prefix(8), id: \.self) { url in
                        Link(destination: URL(string: url) ?? URL(string: "about:blank")!) {
                            Text(url)
                                .font(.caption2)
                                .lineLimit(1)
                        }
                    }
                }
            }

            if let error = message.errorText {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }
        }
        .padding(12)
        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(isFinal ? tint.opacity(0.55) : Color.clear, lineWidth: 1.5)
        )
    }

    private var header: some View {
        HStack(spacing: 6) {
            Circle().fill(tint).frame(width: 8, height: 8)
            Text(message.provider?.displayName ?? "助手")
                .font(.caption.weight(.semibold))
                .foregroundStyle(tint)
            if let stage = message.stageTitle {
                Text(stage).font(.caption).foregroundStyle(.secondary)
            }
            if isFinal {
                Text("最终答案")
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(tint.opacity(0.15), in: Capsule())
                    .foregroundStyle(tint)
            }
            Spacer()
            if message.isStreaming {
                ProgressView().controlSize(.mini)
            }
        }
    }

    private var tint: Color {
        guard let provider = message.provider else { return .gray }
        switch provider {
        case .deepseek: return Color(red: 0.05, green: 0.55, blue: 0.95)
        case .minimax: return Color(red: 0.42, green: 0.31, blue: 0.92)
        }
    }
}

/// 历史对话
struct HistoryView: View {
    @EnvironmentObject private var conversationStore: ConversationStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(conversationStore.conversations) { conversation in
                    Button {
                        conversationStore.select(conversation)
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(conversation.title)
                                .font(.body)
                                .lineLimit(1)
                            HStack(spacing: 8) {
                                Text(conversation.updatedAt.formatted(date: .abbreviated, time: .shortened))
                                Text("\(conversation.turns.count) 轮")
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
                .onDelete { indexSet in
                    for index in indexSet {
                        conversationStore.delete(conversationStore.conversations[index])
                    }
                }
            }
            .navigationTitle("历史对话")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        conversationStore.newConversation()
                        dismiss()
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
        }
    }
}
