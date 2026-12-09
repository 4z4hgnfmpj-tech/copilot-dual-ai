import SwiftUI

/// 工具调用展示
struct ToolEventView: View {
    let record: ToolEventRecord
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .foregroundStyle(tint)
                Text(displayName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint)
                if !record.argumentsJSON.isEmpty, record.argumentsJSON != "{}" {
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) { expanded.toggle() }
                    } label: {
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }

            if expanded, !record.argumentsJSON.isEmpty, record.argumentsJSON != "{}" {
                Text(record.argumentsJSON)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            if let result = record.result {
                Text(result)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(record.isError ? .red : .secondary)
                    .lineLimit(expanded ? 200 : 3)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
    }

    private var icon: String {
        if record.rejected { return "hand.raised.slash.fill" }
        if record.isError { return "exclamationmark.triangle.fill" }
        if record.result == nil { return "ellipsis.circle" }
        return "checkmark.circle.fill"
    }

    private var tint: Color {
        if record.rejected { return .orange }
        if record.isError { return .red }
        if record.result == nil { return .secondary }
        return .green
    }

    private var displayName: String {
        if record.rejected { return "已拒绝：\(record.name)" }
        if record.isError { return "失败：\(record.name)" }
        if record.result == nil { return "正在调用：\(record.name)" }
        return "已调用：\(record.name)"
    }
}
