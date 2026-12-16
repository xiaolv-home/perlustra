import Foundation
import PerlustraCore

/// A cloud service the AI can use. Most speak the OpenAI-compatible protocol; Claude speaks its own.
struct CloudProvider: Identifiable, Hashable {
    let id: String
    let name: String
    let proto: AIProtocol
    let baseURL: String
    let defaultModel: String
    /// Where to get a key.
    let keyPage: String
    /// Built-in hosts are pinned. Only 自定义 and 豆包 (regional endpoints) may change the base URL.
    var allowsCustomBaseURL: Bool { id == "custom" || id == "doubao" }

    func keyID(for base: String) -> String? {
        guard allowsCustomBaseURL else { return id }
        guard let url = AIOrigin.baseURL(base), let origin = AIOrigin(url) else { return nil }
        return "cloud:\(id):\(origin.identifier)"
    }

    static let all: [CloudProvider] = [
        CloudProvider(
            id: "deepseek", name: "DeepSeek", proto: .openAI, baseURL: "https://api.deepseek.com/v1", defaultModel: "deepseek-chat",
            keyPage: "https://platform.deepseek.com/api_keys"),
        CloudProvider(
            id: "qwen", name: "通义千问（阿里云百炼）", proto: .openAI, baseURL: "https://dashscope.aliyuncs.com/compatible-mode/v1",
            defaultModel: "qwen-plus", keyPage: "https://bailian.console.aliyun.com/?apiKey=1"),
        CloudProvider(
            id: "kimi", name: "Kimi（月之暗面）", proto: .openAI, baseURL: "https://api.moonshot.cn/v1", defaultModel: "kimi-latest",
            keyPage: "https://platform.moonshot.cn/console/api-keys"),
        CloudProvider(
            id: "zhipu", name: "智谱 GLM", proto: .openAI, baseURL: "https://open.bigmodel.cn/api/paas/v4", defaultModel: "glm-4-plus",
            keyPage: "https://bigmodel.cn/usercenter/proj-mgmt/apikeys"),
        CloudProvider(
            id: "doubao", name: "豆包（火山方舟）", proto: .openAI, baseURL: "https://ark.cn-beijing.volces.com/api/v3", defaultModel: "",
            keyPage: "https://console.volcengine.com/ark"),
        CloudProvider(
            id: "siliconflow", name: "硅基流动", proto: .openAI, baseURL: "https://api.siliconflow.cn/v1", defaultModel: "deepseek-ai/DeepSeek-V3",
            keyPage: "https://cloud.siliconflow.cn/account/ak"),
        CloudProvider(
            id: "anthropic", name: "Claude（Anthropic）", proto: .anthropic, baseURL: "https://api.anthropic.com", defaultModel: "claude-opus-5-5",
            keyPage: "https://console.anthropic.com/settings/keys"),
        CloudProvider(
            id: "openai", name: "OpenAI", proto: .openAI, baseURL: "https://api.openai.com/v1", defaultModel: "gpt-5",
            keyPage: "https://platform.openai.com/api-keys"),
        CloudProvider(
            id: "openrouter", name: "OpenRouter", proto: .openAI, baseURL: "https://openrouter.ai/api/v1", defaultModel: "openrouter/auto",
            keyPage: "https://openrouter.ai/keys"),
        CloudProvider(id: "custom", name: "自定义（OpenAI 兼容）", proto: .openAI, baseURL: "", defaultModel: "", keyPage: ""),
    ]

    static func find(_ id: String) -> CloudProvider { all.first { $0.id == id } ?? all[0] }
}

/// The AI's settings: which mode, where the models are, and what it may do.
@MainActor
final class AIConfig: ObservableObject {
    static let shared = AIConfig()
    private let d = UserDefaults.standard
    /// The debug harness may pick a model for its runs without changing the user's choice.
    private func save(_ v: Any, _ key: String) { if !AppEnvironment.isScripted { d.set(v, forKey: key) } }

    enum Mode: String { case local, cloud }

    @Published var mode: Mode { didSet { save(mode.rawValue, "ai.mode") } }
    @Published var localBaseURL: String { didSet { save(localBaseURL, "ai.local.base") } }
    @Published var instructionsOverride: String { didSet { save(instructionsOverride, "ai.instructions") } }
    @Published var localModel: String { didSet { save(localModel, "ai.local.model") } }
    @Published var providerID: String { didSet { save(providerID, "ai.cloud.provider") } }
    /// Per-provider overrides (base URL for 自定义 / 豆包 endpoints, chosen model).
    @Published var cloudBaseURLs: [String: String] { didSet { save(cloudBaseURLs, "ai.cloud.bases") } }
    @Published var cloudModels: [String: String] { didSet { save(cloudModels, "ai.cloud.models") } }
    /// The AI may run Terminal commands (each one still needs a click to allow).
    @Published var allowCommands: Bool { didSet { save(allowCommands, "ai.allowCommands") } }
    /// Skills switched off (by folder path).
    @Published var disabledSkills: Set<String> { didSet { save(Array(disabledSkills), "ai.disabledSkills") } }

    private init() {
        mode = Mode(rawValue: d.string(forKey: "ai.mode") ?? "") ?? .local
        localBaseURL = d.string(forKey: "ai.local.base") ?? "http://127.0.0.1:1234/v1"
        instructionsOverride = d.string(forKey: "ai.instructions") ?? ""
        localModel = d.string(forKey: "ai.local.model") ?? ""
        providerID = d.string(forKey: "ai.cloud.provider") ?? "deepseek"
        cloudBaseURLs = d.dictionary(forKey: "ai.cloud.bases") as? [String: String] ?? [:]
        cloudModels = d.dictionary(forKey: "ai.cloud.models") as? [String: String] ?? [:]
        allowCommands = d.bool(forKey: "ai.allowCommands")
        disabledSkills = Set(d.stringArray(forKey: "ai.disabledSkills") ?? [])
        // Freeze legacy credentials to the origin used before this version's first edit.
        for provider in CloudProvider.all where provider.allowsCustomBaseURL {
            let key = "ai.legacyOrigin." + provider.id
            if d.object(forKey: key) == nil {
                save(provider.keyID(for: cloudBaseURL(provider)) ?? "", key)
            }
        }
    }

    var provider: CloudProvider { CloudProvider.find(providerID) }

    func cloudBaseURL(_ p: CloudProvider) -> String {
        guard p.allowsCustomBaseURL else { return p.baseURL }
        let override = cloudBaseURLs[p.id] ?? ""
        return override.isEmpty ? p.baseURL : override
    }
    func cloudModel(_ p: CloudProvider) -> String { cloudModels[p.id].flatMap { $0.isEmpty ? nil : $0 } ?? p.defaultModel }

    private func legacyID(_ p: CloudProvider, for id: String) -> String? {
        d.string(forKey: "ai.legacyOrigin." + p.id) == id ? p.id : nil
    }

    func apiKey(_ p: CloudProvider) -> String? {
        guard let id = p.keyID(for: cloudBaseURL(p)) else { return nil }
        return AIKeyStore.shared.key(id, legacy: legacyID(p, for: id))
    }

    func setAPIKey(_ key: String, for p: CloudProvider) throws {
        guard let id = p.keyID(for: cloudBaseURL(p)) else { throw AIError("请先填写有效的接口地址") }
        try AIKeyStore.shared.setChecked(key, for: id, legacy: legacyID(p, for: id))
        objectWillChange.send()
    }

    private func localKeyID(_ url: URL) -> String {
        "local:" + (AIOrigin(url)?.identifier ?? "")
    }

    var localAPIKey: String? {
        guard let url = try? localURL(localBaseURL) else { return nil }
        return AIKeyStore.shared.key(localKeyID(url))
    }

    func setLocalAPIKey(_ key: String) throws {
        let url = try localURL(localBaseURL)
        try AIKeyStore.shared.setChecked(key, for: localKeyID(url))
        objectWillChange.send()
    }

    private func localURL(_ raw: String) throws -> URL {
        guard let url = AIOrigin.baseURL(raw)
        else { throw AIError("本地模型地址不对，请在设置里检查") }
        guard FileAccessPolicy.isLoopback(url: url) else {
            throw AIError("本地模式只连接本机。其他地址请使用「云端 API › 自定义」。")
        }
        return url
    }

    func localEndpoint(_ raw: String, model: String = "") throws -> AIEndpoint {
        let url = try localURL(raw)
        return AIEndpoint(proto: .openAI, baseURL: url, model: model, apiKey: AIKeyStore.shared.key(localKeyID(url)), restrictRedirects: true)
    }

    /// Where requests go right now, or what is missing.
    func endpoint() throws -> AIEndpoint {
        switch mode {
        case .local:
            let model = localModel.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !model.isEmpty else { throw AIError("请到「设置 › AI」填写模型名称，或在 AI 面板选择模型。") }
            return try localEndpoint(localBaseURL, model: model)
        case .cloud: return try cloudEndpoint(provider)
        }
    }

    func cloudEndpoint(_ p: CloudProvider, requireModel: Bool = true) throws -> AIEndpoint {
        guard let url = AIOrigin.baseURL(cloudBaseURL(p)) else { throw AIError("请在设置里填写「\(p.name)」的接口地址") }
        guard let key = apiKey(p) else { throw AIError("还没填「\(p.name)」的 API Key（设置 › AI）") }
        let model = cloudModel(p).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !requireModel || !model.isEmpty else { throw AIError("请在设置里选择「\(p.name)」的模型") }
        return AIEndpoint(proto: p.proto, baseURL: url, model: model, apiKey: key)
    }

    var summary: String {
        switch mode {
        case .local: return localModel.isEmpty ? "本地 · 未选模型" : "本地 · " + Self.shortModel(localModel)
        case .cloud: return "云端 · " + provider.name.components(separatedBy: "（").first! + " · " + Self.shortModel(cloudModel(provider))
        }
    }

    static func shortModel(_ m: String) -> String { m.split(separator: "/").last.map(String.init) ?? m }

    /// Finds a running local model server (LM Studio, Ollama, llama.cpp, vLLM) and its models.
    func detectLocal(allowFallback: Bool = true) async -> (base: String, models: [String])? {
        var candidates = [localBaseURL]
        for c in ["http://127.0.0.1:1234/v1", "http://127.0.0.1:11434/v1", "http://127.0.0.1:8080/v1", "http://127.0.0.1:8000/v1"]
        where allowFallback && localAPIKey == nil && !candidates.contains(c) {
            candidates.append(c)
        }
        for c in candidates {
            guard !Task.isCancelled else { return nil }
            guard let endpoint = try? localEndpoint(c) else { continue }
            if let models = try? await AIClients.listModels(endpoint), !models.isEmpty {
                return (c, models)
            }
        }
        return nil
    }
}
