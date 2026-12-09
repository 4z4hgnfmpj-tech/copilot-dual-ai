import SwiftUI

/// 工具审批中心：模型要执行本地工具 / MCP 工具时，先问用户一次。
@MainActor
final class ToolApprovalCenter: ObservableObject, ToolApprovalProviding {
    struct Request: Identifiable {
        let id = UUID()
        let tool: ToolSpec
        let call: ToolCallRequest
    }

    @Published var pending: Request?

    private var continuation: CheckedContinuation<Bool, Never>?

    func requestApproval(tool: ToolSpec, call: ToolCallRequest) async -> Bool {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            self.pending = Request(tool: tool, call: call)
        }
    }

    func resolve(_ allowed: Bool) {
        let continuation = self.continuation
        self.continuation = nil
        pending = nil
        continuation?.resume(returning: allowed)
    }
}

/// 审批弹窗
struct ToolApprovalSheet: View {
    let request: ToolApprovalCenter.Request
    let onResolve: (Bool) -> Void

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Label("模型想调用这个工具", systemImage: "wrench.and.screwdriver.fill")
                    .font(.headline)
                    .foregroundStyle(.orange)

                Text(request.tool.name)
                    .font(.system(.title3, design: .monospaced).weight(.semibold))

                if !request.tool.description.isEmpty {
                    Text(request.tool.description)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                if let arguments = prettyArguments(request.call.argumentsJSON), !arguments.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("参数")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(arguments)
                            .font(.system(.caption, design: .monospaced))
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
                    }
                }

                Text(request.tool.origin == .builtin
                     ? "这是 App 内置工具，执行不会影响其它 App。"
                     : "这是 MCP 服务器提供的工具，可能在你的电脑上执行命令或读写文件。")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer()
            }
            .padding(20)
            .navigationTitle("确认执行")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("拒绝") { onResolve(false) }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("允许") { onResolve(true) }
                        .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func prettyArguments(_ json: String) -> String? {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              !object.isEmpty else { return nil }
        return object.keys.sorted().map { "\($0) = \(object[$0] ?? "")" }.joined(separator: "\n")
    }
}
