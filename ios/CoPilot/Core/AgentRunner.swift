import Foundation

/// 工具审批接口：客户端工具执行前问一次用户
@MainActor
protocol ToolApprovalProviding: AnyObject {
    func requestApproval(tool: ToolSpec, call: ToolCallRequest) async -> Bool
}

/// 一次运行的产出
struct AgentRunOutcome {
    var result: AgentTurnResult
    var error: String?
}

/// 多轮工具循环执行器
@MainActor
final class AgentRunner {
    let registry: ToolRegistry
    weak var approvalProvider: ToolApprovalProviding?
    /// 最多循环多少轮工具调用
    var maxRounds: Int = 4

    init(registry: ToolRegistry, approvalProvider: ToolApprovalProviding? = nil) {
        self.registry = registry
        self.approvalProvider = approvalProvider
    }

    func run(prompt: String,
             attachments: [AgentAttachment],
             history: [AgentTurn],
             tools: [ToolSpec],
             backend: ChatBackend,
             emit: @escaping (AgentEvent) -> Void) async -> AgentRunOutcome {
        var turns = history
        turns.append(AgentTurn(role: .user, text: prompt, attachments: attachments))
        var last = AgentTurnResult()

        for _ in 0..<max(1, maxRounds) {
            do {
                let result = try await backend.runOnce(history: turns, tools: tools, emit: emit)
                last = result
                if result.toolCalls.isEmpty { break }

                var payloads: [ToolResultPayload] = []
                for call in result.toolCalls {
                    emit(.toolCallRequested(call))
                    let spec = tools.first(where: { $0.name == call.name })
                    var approved = true
                    if let spec, spec.requiresApproval, let provider = approvalProvider {
                        approved = await provider.requestApproval(tool: spec, call: call)
                    }
                    if !approved {
                        let payload = ToolResultPayload(id: call.id,
                                                        name: call.name,
                                                        content: "用户拒绝了这次工具调用。",
                                                        isError: true)
                        payloads.append(payload)
                        emit(.toolResult(payload))
                        continue
                    }
                    do {
                        let output = try await registry.execute(call)
                        let payload = ToolResultPayload(id: call.id, name: call.name, content: output, isError: false)
                        payloads.append(payload)
                        emit(.toolResult(payload))
                    } catch {
                        let payload = ToolResultPayload(id: call.id,
                                                        name: call.name,
                                                        content: "工具执行失败：\(error.localizedDescription)",
                                                        isError: true)
                        payloads.append(payload)
                        emit(.toolResult(payload))
                    }
                }

                turns.append(AgentTurn(role: .assistant, text: result.text, toolCalls: result.toolCalls))
                turns.append(AgentTurn(role: .tool, toolResults: payloads))
            } catch {
                let message = (error as? APIError)?.message ?? error.localizedDescription
                return AgentRunOutcome(result: last, error: message)
            }
        }
        emit(.finished)
        return AgentRunOutcome(result: last, error: nil)
    }
}
