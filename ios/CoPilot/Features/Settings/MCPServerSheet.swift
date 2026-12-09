import SwiftUI

/// 添加 / 编辑一个 MCP 服务器
struct MCPServerSheet: View {
    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var url: String
    @State private var authHeader: String
    @State private var authValue: String

    private let existing: MCPServerConfig?
    let onSave: (MCPServerConfig) -> Void

    init(server: MCPServerConfig?, onSave: @escaping (MCPServerConfig) -> Void) {
        existing = server
        _name = State(initialValue: server?.name ?? "")
        _url = State(initialValue: server?.url ?? "")
        _authHeader = State(initialValue: server?.authHeaderName ?? "Authorization")
        _authValue = State(initialValue: server?.authValue ?? "")
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("基本信息") {
                    TextField("名称（例如：我的服务器）", text: $name)
                    TextField("地址（例如 https://host/mcp）", text: $url)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                }
                Section {
                    TextField("鉴权头（留空则不发送）", text: $authHeader)
                    SecureField("鉴权值（存本机 Keychain）", text: $authValue)
                } header: {
                    Text("鉴权")
                } footer: {
                    Text("留空则不发送鉴权头。Authorization 会自动加 Bearer 前缀。")
                }
            }
            .navigationTitle(existing == nil ? "添加 MCP 服务器" : "编辑 MCP 服务器")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        var server = existing ?? MCPServerConfig(name: name, url: url)
                        server.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        server.url = url.trimmingCharacters(in: .whitespacesAndNewlines)
                        server.authHeaderName = authHeader.trimmingCharacters(in: .whitespacesAndNewlines)
                        server.authValue = authValue
                        onSave(server)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              || url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
