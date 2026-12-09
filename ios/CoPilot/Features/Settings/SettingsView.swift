import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var toolRegistry: ToolRegistry
    @Environment(\.dismiss) private var dismiss

    @State private var editing: ProviderID = .deepseek
    @State private var keyDrafts: [String: String] = [:]
    @State private var showKey: Bool = false
    @State private var testStatus: String?
    @State private var testing = false
    @State private var serverStatus: String?
    @State private var showServerEditor = false
    @State private var editingServer: MCPServerConfig?

    var body: some View {
        NavigationStack {
            Form {
                providerSection
                capabilitiesSection
                mcpSection
                collaborationSection
                promptSection
                contextSection
                aboutSection
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .sheet(isPresented: $showServerEditor) {
                MCPServerSheet(server: editingServer) { server in
                    saveServer(server)
                }
            }
        }
    }

    // MARK: - 供应商

    private var providerSection: some View {
        Section {
            Picker("供应商", selection: $editing) {
                ForEach(ProviderID.allCases) { provider in
                    Text(provider.displayName).tag(provider)
                }
            }
            .pickerStyle(.segmented)

            HStack {
                Text("API Key")
                Spacer()
                Group {
                    if showKey {
                        TextField("sk-...", text: apiKeyBinding)
                    } else {
                        SecureField("sk-...", text: apiKeyBinding)
                    }
                }
                .multilineTextAlignment(.trailing)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)

                Button {
                    showKey.toggle()
                } label: {
                    Image(systemName: showKey ? "eye.slash" : "eye")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            if !settingsStore.apiKey(for: editing).isEmpty {
                Label("已配置，保存在本机 Keychain", systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
            }

            if editing == .minimax {
                Picker("接入区域", selection: binding(for: \.region)) {
                    Text("中国站").tag("cn")
                    Text("国际站").tag("global")
                }
                .pickerStyle(.segmented)
                .onChange(of: settingsStore.config(for: .minimax).region) { newValue in
                    var config = settingsStore.config(for: .minimax)
                    config.baseURL = ProviderID.defaultBaseURL(for: .minimax, region: newValue)
                    settingsStore.update(config: config)
                }
            }

            TextField("Base URL", text: binding(for: \.baseURL))
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .keyboardType(.URL)

            HStack {
                TextField("模型", text: binding(for: \.model))
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                Menu {
                    ForEach(editing.suggestedModels, id: \.self) { model in
                        Button(model) {
                            var config = settingsStore.config(for: editing)
                            config.model = model
                            settingsStore.update(config: config)
                        }
                    }
                } label: {
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("温度")
                    Spacer()
                    Text(String(format: "%.1f", settingsStore.config(for: editing).temperature))
                        .foregroundStyle(.secondary)
                }
                Slider(value: binding(for: \.temperature), in: 0...1.5, step: 0.1)
            }

            Stepper("最大输出 \(settingsStore.config(for: editing).maxTokens) token",
                    value: binding(for: \.maxTokens), in: 256...65536, step: 256)

            if editing == .minimax {
                Picker("思考深度", selection: binding(for: \.reasoningEffort)) {
                    Text("不指定").tag("")
                    Text("low").tag("low")
                    Text("medium").tag("medium")
                    Text("high").tag("high")
                    Text("xhigh").tag("xhigh")
                    Text("max").tag("max")
                }
            } else {
                Toggle("思考模式（deepseek-reasoner 风格）", isOn: binding(for: \.thinkingEnabled))
            }

            Stepper("超时 \(settingsStore.config(for: editing).timeoutSeconds) 秒",
                    value: binding(for: \.timeoutSeconds), in: 30...600, step: 15)

            Button {
                testConnection()
            } label: {
                HStack {
                    Text("测试连接")
                    if testing {
                        Spacer()
                        ProgressView().controlSize(.small)
                    }
                }
            }
            .disabled(testing)

            if let status = testStatus {
                Text(status)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("模型接入")
        } footer: {
            Text("Key 存在手机 Keychain 里，不上传任何服务器。Base URL 与模型名都可以按自己的账号改。")
        }
    }

    // MARK: - 能力

    private var capabilitiesSection: some View {
        Section {
            Toggle("DeepSeek 联网搜索", isOn: $settingsStore.settings.deepSeekWebSearch)
            Toggle("MiniMax 联网搜索", isOn: $settingsStore.settings.miniMaxWebSearch)
            Toggle("手机本地工具", isOn: $settingsStore.settings.localToolsEnabled)
            Toggle("MCP 工具", isOn: $settingsStore.settings.mcpEnabled)
            Toggle("执行工具前先问我", isOn: $settingsStore.settings.toolApprovalRequired)
        } header: {
            Text("能力")
        } footer: {
            Text("联网搜索由模型服务端执行，不需要额外的 Key：DeepSeek 只有 deepseek-flash 系列支持，MiniMax 走 Anthropic 协议。关掉「先问我」后，工具会直接执行。")
        }
    }

    // MARK: - MCP

    private var mcpSection: some View {
        Section {
            if settingsStore.settings.mcpServers.isEmpty {
                Text("还没有配置 MCP 服务器")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            ForEach(settingsStore.settings.mcpServers) { server in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Toggle("", isOn: Binding(
                            get: { server.enabled },
                            set: { newValue in
                                updateServer(server) { $0.enabled = newValue }
                            }
                        ))
                        .labelsHidden()
                        VStack(alignment: .leading, spacing: 2) {
                            Text(server.name).font(.subheadline.weight(.semibold))
                            Text(server.url).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        Button("删除") {
                            removeServer(server)
                        }
                        .font(.caption)
                        .foregroundStyle(.red)
                    }
                }
            }
            Button {
                editingServer = nil
                showServerEditor = true
            } label: {
                Label("添加 MCP 服务器", systemImage: "plus.circle")
            }
            if !settingsStore.settings.mcpServers.isEmpty {
                Button {
                    for server in settingsStore.settings.mcpServers where server.enabled {
                        connect(server: server)
                    }
                } label: {
                    Label("重新连接全部", systemImage: "arrow.clockwise")
                }
            }
            if let status = serverStatus {
                Text(status).font(.caption).foregroundStyle(.secondary)
            }
        } header: {
            Text("MCP 服务器")
        } footer: {
            Text("MCP 让 App 调用你自己服务器上的工具（比如跑命令、读写文件），能力上限就是你给它开的那些。鉴权值存在本机 Keychain。")
        }
    }

    // MARK: - 协同

    private var collaborationSection: some View {
        Section {
            Picker("默认模式", selection: $settingsStore.settings.mode) {
                ForEach(CollaborationMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }

            Picker("起草模型", selection: $settingsStore.settings.draftProvider) {
                ForEach(ProviderID.allCases) { provider in
                    Text(provider.displayName).tag(provider)
                }
            }

            Picker("优化 / 评审模型", selection: $settingsStore.settings.reviewProvider) {
                ForEach(ProviderID.allCases) { provider in
                    Text(provider.displayName).tag(provider)
                }
            }

            Picker("融合 / 定稿模型", selection: $settingsStore.settings.mergeProvider) {
                ForEach(ProviderID.allCases) { provider in
                    Text(provider.displayName).tag(provider)
                }
            }

            Stepper("额外轮数：\(settingsStore.settings.relayRounds)",
                    value: $settingsStore.settings.relayRounds, in: 1...3)
        } header: {
            Text("协同")
        } footer: {
            Text("接力 = 起草 → 优化 → (轮数≥3 时) 定稿；互评 = 回答 → 评审改进 → (轮数≥3 时) 定稿；并行 = 两个模型同时作答，再融合成一份。")
        }
    }

    // MARK: - 提示词

    private var promptSection: some View {
        Section {
            promptEditor(title: "系统提示词", text: $settingsStore.settings.systemPrompt, height: 90)
            promptEditor(title: "起草模板（{{prompt}}）", text: $settingsStore.settings.draftTemplate, height: 90)
            promptEditor(title: "优化模板（{{prompt}} {{draft}}）", text: $settingsStore.settings.refineTemplate, height: 120)
            promptEditor(title: "互评模板（{{prompt}} {{draft}}）", text: $settingsStore.settings.critiqueTemplate, height: 120)
            promptEditor(title: "融合模板（{{prompt}} {{answerA}} {{answerB}}）", text: $settingsStore.settings.mergeTemplate, height: 120)
            promptEditor(title: "定稿模板（{{prompt}} {{draft}}）", text: $settingsStore.settings.finalTemplate, height: 120)
        } header: {
            Text("提示词模板")
        } footer: {
            Text("双大括号里的变量会被替换成对应的内容。")
        }
    }

    private func promptEditor(title: String, text: Binding<String>, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            TextEditor(text: text)
                .font(.footnote)
                .frame(height: height)
                .scrollContentBackground(.hidden)
        }
        .padding(.vertical, 4)
    }

    // MARK: - 上下文

    private var contextSection: some View {
        Section {
            Toggle("带上历史对话", isOn: $settingsStore.settings.includeHistory)
            Stepper("携带最近 \(settingsStore.settings.maxHistoryTurns) 轮",
                    value: $settingsStore.settings.maxHistoryTurns, in: 0...20)
        } header: {
            Text("上下文")
        } footer: {
            Text("只把每轮的最终答案带进下一轮，节省 token。")
        }
    }

    // MARK: - 关于

    private var aboutSection: some View {
        Section("关于") {
            LabeledContent("版本", value: "1.0")
            LabeledContent("数据", value: "全部保存在本机")
            Link(destination: URL(string: "https://api-docs.deepseek.com/")!) {
                Label("DeepSeek 文档", systemImage: "arrow.up.right.square")
            }
            Link(destination: URL(string: "https://platform.minimax.io/docs")!) {
                Label("MiniMax 文档", systemImage: "arrow.up.right.square")
            }
        }
    }

    // MARK: - 辅助

    private func binding<Value>(for keyPath: WritableKeyPath<ProviderConfig, Value>) -> Binding<Value> {
        Binding(
            get: { settingsStore.config(for: editing)[keyPath: keyPath] },
            set: { newValue in
                var config = settingsStore.config(for: editing)
                config[keyPath: keyPath] = newValue
                settingsStore.update(config: config)
            }
        )
    }

    private func updateServer(_ server: MCPServerConfig, _ mutate: (inout MCPServerConfig) -> Void) {
        var list = settingsStore.settings.mcpServers
        guard let index = list.firstIndex(where: { $0.id == server.id }) else { return }
        mutate(&list[index])
        settingsStore.settings.mcpServers = list
    }

    private func removeServer(_ server: MCPServerConfig) {
        toolRegistry.disconnect(serverID: server.id)
        settingsStore.settings.mcpServers.removeAll { $0.id == server.id }
    }

    private func saveServer(_ server: MCPServerConfig) {
        var list = settingsStore.settings.mcpServers
        if let index = list.firstIndex(where: { $0.id == server.id }) {
            list[index] = server
        } else {
            list.append(server)
        }
        settingsStore.settings.mcpServers = list
        connect(server: server)
    }

    private func connect(server: MCPServerConfig) {
        serverStatus = "正在连接 (server.name)…"
        Task { @MainActor in
            do {
                let tools = try await toolRegistry.connect(server: server)
                serverStatus = "\(server.name) 连接成功，可用工具 \(tools.count) 个"
            } catch {
                serverStatus = "\(server.name) 连接失败：\(error.localizedDescription)"
            }
        }
    }

    /// 按供应商各自维护草稿：切换供应商不会把 Key 串到另一个供应商上
    private var apiKeyBinding: Binding<String> {
        Binding(
            get: {
                if let draft = keyDrafts[editing.rawValue] { return draft }
                return settingsStore.apiKey(for: editing)
            },
            set: { newValue in
                keyDrafts[editing.rawValue] = newValue
                settingsStore.setAPIKey(newValue, for: editing)
            }
        )
    }

    private func testConnection() {
        testing = true
        testStatus = nil
        let provider = editing
        var config = settingsStore.config(for: provider)
        let key = settingsStore.apiKey(for: provider)
        guard !key.isEmpty else {
            testStatus = "还没填 API Key"
            testing = false
            return
        }
        config.maxTokens = 16
        config.temperature = 0
        Task { @MainActor in
            do {
                let response = try await APIClient.complete(
                    request: ProviderRequest(
                        config: config,
                        apiKey: key,
                        messages: [ChatCompletionMessage(role: "user", content: "ping")],
                        stream: false
                    )
                )
                let reply = response.choices?.first?.message?.content ?? ""
                testStatus = "连接成功：\(config.name) 返回「\(String(reply.prefix(24)))」"
            } catch {
                testStatus = "连接失败：\((error as? APIError)?.message ?? error.localizedDescription)"
            }
            testing = false
        }
    }
}
