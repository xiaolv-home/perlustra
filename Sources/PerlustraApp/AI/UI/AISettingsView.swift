import SwiftUI
import AppKit
import PerlustraCore

/// 设置 › AI: the local server, cloud keys, and what the AI may do.
struct AISettingsView: View {
    @ObservedObject var config = AIConfig.shared
    @State private var keyDraft = ""
    @State private var localStatus = ""
    @State private var localKeyDraft = ""
    @State private var localModels: [String] = []
    @State private var detectedBase = ""
    @State private var detecting = false
    @State private var testStatus = ""
    @State private var testing = false
    @State private var instructionDraft: String?
    @State private var instructionsSaved = false

    private var currentInstructions: String {
        config.instructionsOverride.isEmpty ? AISession.defaultInstructions : config.instructionsOverride
    }

    var body: some View {
        Form {
            Section("使用哪种模式") {
                Picker("模式", selection: $config.mode) {
                    Text("本地（只连 localhost / 127.0.0.1）").tag(AIConfig.Mode.local)
                    Text("云端 API").tag(AIConfig.Mode.cloud)
                }
                .pickerStyle(.radioGroup)
            }
            Section("本地模型（LM Studio / Ollama / llama.cpp）") {
                HStack {
                    TextField("接口地址", text: $config.localBaseURL).font(Theme.mono(11.5))
                    Button("检测模型") { detect() }.disabled(detecting)
                    Button("自动查找") { detect(automatic: true) }.disabled(detecting)
                }
                HStack {
                    TextField("模型", text: $config.localModel, prompt: Text("填写服务提供的完整模型名称")).font(Theme.mono(11.5))
                    if !localModels.isEmpty {
                        Menu("选择模型") {
                            ForEach(localModels, id: \.self) { name in Button(name) { config.localModel = name } }
                        }.fixedSize()
                    }
                }
                HStack {
                    SecureField(
                        "API Key（可选）", text: $localKeyDraft,
                        prompt: Text(config.localAPIKey == nil ? "无需鉴权时留空" : "已保存，可输入新 Key 替换")
                    )
                    .onSubmit { _ = saveLocalKey() }
                    Button("保存") { _ = saveLocalKey() }.disabled(localKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if config.localAPIKey != nil {
                        Button("删除") {
                            localKeyDraft = ""; _ = saveLocalKey(remove: true)
                        }
                    }
                }
                if !localStatus.isEmpty { Text(localStatus).font(.system(size: 11)).foregroundStyle(.secondary) }
                Text("本地模式只连接本机，Key 按接口的协议、主机和端口保存。局域网或其他服务器请使用「云端 API › 自定义」。需要模型支持工具调用。")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Section("云端 API") {
                Picker("服务", selection: $config.providerID) {
                    ForEach(CloudProvider.all) { p in Text(p.name).tag(p.id) }
                }
                let p = config.provider
                HStack {
                    SecureField(config.apiKey(p) == nil ? "粘贴 API Key" : "已保存（重新粘贴可替换）", text: $keyDraft)
                        .onSubmit { saveKey() }
                    Button("保存") { saveKey() }.disabled(keyDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                    if config.apiKey(p) != nil {
                        Button("删除") { saveKey(remove: true) }
                    }
                }
                if !p.keyPage.isEmpty {
                    Link("去「\(p.name)」申请 API Key", destination: URL(string: p.keyPage)!).font(.system(size: 11))
                }
                if p.allowsCustomBaseURL {
                    TextField("接口地址", text: Binding(get: { config.cloudBaseURL(p) }, set: { config.cloudBaseURLs[p.id] = $0 }))
                        .font(Theme.mono(11.5))
                    Text("这个地址会收到 API Key 和你发给 AI 的文件内容。")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                } else {
                    LabeledContent("接口地址") {
                        Text(p.baseURL).font(Theme.mono(11.5)).textSelection(.enabled)
                    }
                }
                TextField("模型", text: Binding(get: { config.cloudModel(p) }, set: { config.cloudModels[p.id] = $0 }))
                    .font(Theme.mono(11.5))
                HStack {
                    Button(testing ? "测试中…" : "测试连接") { test() }.disabled(testing)
                    Text(testStatus).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
                }
                Text("API Key 只保存在这台 Mac 上（仅你的账户可读），不会弹出钥匙串密码。云端模式会把你让 AI 处理的文件内容发给该服务。")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Section("AI 指令") {
                DisclosureGroup("查看或编辑系统指令") {
                    TextEditor(
                        text: Binding(
                            get: { instructionDraft ?? currentInstructions },
                            set: {
                                instructionDraft = $0; instructionsSaved = false
                            }
                        )
                    )
                    .font(.system(size: 12))
                    .frame(minHeight: 165)
                    .accessibilityLabel("AI 指令")
                    HStack {
                        Button("保存指令") {
                            let text = (instructionDraft ?? currentInstructions).trimmingCharacters(in: .whitespacesAndNewlines)
                            config.instructionsOverride = text == AISession.defaultInstructions ? "" : text
                            instructionDraft = nil
                            instructionsSaved = true
                        }
                        .disabled(instructionDraft == nil || instructionDraft == currentInstructions)
                        Button("恢复默认") {
                            config.instructionsOverride = ""
                            instructionDraft = nil
                            instructionsSaved = true
                        }
                        .disabled(config.instructionsOverride.isEmpty && instructionDraft == nil)
                        if instructionsSaved {
                            Text("已保存，下次请求生效").font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    }
                    Text("适用于本地和云端模型。模型身份及可用技能由应用自动附加。")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            Section("AI 能做的事") {
                Toggle("允许 AI 运行终端命令（每条命令都要你点「允许」）", isOn: $config.allowCommands)
                Text("开启后，依赖 Python 脚本的技能（例如部分 Office 文档技能）才能完整运行。AI 只能写入你的个人文件夹，覆盖已有文件前会先问你。")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Button("管理技能…") { AISkillsWindow.show() }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .onChange(of: config.localBaseURL) { _, base in
            localKeyDraft = ""
            if base != detectedBase { localModels = []; localStatus = "" }
        }
        .onChange(of: config.cloudBaseURLs) { _, _ in
            keyDraft = ""; testStatus = ""
        }
        .onChange(of: config.providerID) { _, _ in
            keyDraft = ""; testStatus = ""
        }
    }

    private func saveKey(remove: Bool = false) {
        do {
            try config.setAPIKey(remove ? "" : keyDraft, for: config.provider)
            keyDraft = ""
            if remove { testStatus = "已删除当前地址的 API Key" } else { test() }
        } catch {
            testStatus = error.localizedDescription
        }
    }

    private func saveLocalKey(remove: Bool = false) -> Bool {
        do {
            try config.setLocalAPIKey(remove ? "" : localKeyDraft)
            localKeyDraft = ""
            localStatus = remove ? "已删除当前地址的 API Key" : "已保存 API Key"
            return true
        } catch {
            localStatus = error.localizedDescription
            return false
        }
    }

    private func detect(automatic: Bool = false) {
        if !localKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !saveLocalKey() { return }
        let base = config.localBaseURL
        detecting = true
        localStatus = "查找中…"
        Task {
            defer { detecting = false }
            do {
                let endpoint = try config.localEndpoint(base)
                let found: (base: String, models: [String])
                if automatic, config.localAPIKey == nil {
                    guard let result = await config.detectLocal() else { throw AIError("未找到本机服务，请检查接口地址或手动填写模型。") }
                    found = result
                } else {
                    found = (base, try await AIClients.listModels(endpoint))
                }
                guard config.localBaseURL == base else { return }
                detectedBase = found.base
                if found.base != base { config.localBaseURL = found.base }
                localModels = Array(Set(found.models)).sorted()
                if config.localModel.isEmpty { config.localModel = AIModelList.preferred(localModels) }
                localStatus = localModels.isEmpty ? "服务已连接，可手动填写模型名称。" : "找到 \(localModels.count) 个模型"
            } catch {
                guard config.localBaseURL == base else { return }
                localModels = []
                localStatus = error.localizedDescription
            }
        }
    }

    private func test() {
        testing = true
        testStatus = ""
        let p = config.provider
        Task {
            defer { testing = false }
            let e: AIEndpoint
            do { e = try config.cloudEndpoint(p, requireModel: false) } catch {
                testStatus = error.localizedDescription
                return
            }
            do {
                let models = try await AIClients.listModels(e)
                guard config.provider == p, (try? config.cloudEndpoint(p, requireModel: false)) == e else { return }
                testStatus = "✓ 连接成功" + (models.isEmpty ? "" : "，可用模型 \(models.count) 个")
            } catch {
                guard config.provider == p, (try? config.cloudEndpoint(p, requireModel: false)) == e else { return }
                testStatus = AIHTTP.describe(error, endpoint: e)
            }
        }
    }
}
