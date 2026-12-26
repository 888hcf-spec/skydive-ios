import Foundation
import Security
import SwiftUI

// 文字指令模式的模型厂商配置。实时语音仍走 ChatGPT 账号专有协议，
// 这里的 OpenAI 兼容接口只用于 GlidePanel 的文字模式（最多 3 步）。
struct ModelProviderPreset: Identifiable, Hashable {
    let id: String
    let name: String
    let defaultBaseURL: String
    let defaultModel: String
    let supportsVision: Bool

    static let deepseek = ModelProviderPreset(
        id: "deepseek", name: "DeepSeek",
        defaultBaseURL: "https://api.deepseek.com",
        defaultModel: "deepseek-chat", supportsVision: false)
    static let openAI = ModelProviderPreset(
        id: "openai", name: "OpenAI",
        defaultBaseURL: "https://api.openai.com/v1",
        defaultModel: "gpt-4.1-mini", supportsVision: true)
    static let custom = ModelProviderPreset(
        id: "custom", name: "自定义",
        defaultBaseURL: "", defaultModel: "", supportsVision: false)
    static let all: [ModelProviderPreset] = [.deepseek, .openAI, .custom]

    static func named(_ id: String) -> ModelProviderPreset {
        all.first { $0.id == id } ?? .deepseek
    }
}

struct ModelAPIConfig: Sendable {
    var providerID: String
    var providerName: String
    var baseURL: String
    var model: String
    var apiKey: String
    var supportsVision: Bool

    var chatCompletionsURL: URL? {
        var base = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        guard !base.isEmpty else { return nil }
        let full = base.hasSuffix("/chat/completions") ? base : base + "/chat/completions"
        guard let url = URL(string: full),
              let scheme = url.scheme, scheme == "https" || scheme == "http",
              url.host != nil else { return nil }
        return url
    }

    var isComplete: Bool {
        chatCompletionsURL != nil
            && !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

// 非敏感配置存 UserDefaults；API Key 只存钥匙串，绝不写入仓库或日志。
enum ModelAPIStore {
    private static let providerKey = "skydive.model.provider"
    private static let baseURLKey = "skydive.model.baseURL"
    private static let modelKey = "skydive.model.model"
    private static let visionKey = "skydive.model.supportsVision"

    static func load() -> ModelAPIConfig {
        let defaults = UserDefaults.standard
        let preset = ModelProviderPreset.named(defaults.string(forKey: providerKey) ?? ModelProviderPreset.deepseek.id)
        return ModelAPIConfig(
            providerID: preset.id,
            providerName: preset.name,
            baseURL: defaults.string(forKey: baseURLKey) ?? preset.defaultBaseURL,
            model: defaults.string(forKey: modelKey) ?? preset.defaultModel,
            apiKey: key(for: preset.id),
            supportsVision: defaults.object(forKey: visionKey) as? Bool ?? preset.supportsVision)
    }

    static func save(_ config: ModelAPIConfig) throws {
        let defaults = UserDefaults.standard
        defaults.set(config.providerID, forKey: providerKey)
        defaults.set(config.baseURL, forKey: baseURLKey)
        defaults.set(config.model, forKey: modelKey)
        defaults.set(config.supportsVision, forKey: visionKey)
        try writeKey(config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines), for: config.providerID)
    }

    private static func query(for providerID: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "Glide") + ".modelapi",
         kSecAttrAccount as String: providerID]
    }

    static func key(for providerID: String) -> String {
        var q = query(for: providerID)
        q[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }

    private static func writeKey(_ key: String, for providerID: String) throws {
        if key.isEmpty {
            let status = SecItemDelete(query(for: providerID) as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw GlideError("无法删除已保存的 API Key，请解锁 iPhone 后重试。")
            }
            return
        }
        let attributes: [String: Any] = [
            kSecValueData as String: Data(key.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status = SecItemUpdate(query(for: providerID) as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query(for: providerID).merging(attributes) { _, v in v } as CFDictionary, nil)
        }
        guard status == errSecSuccess else {
            throw GlideError("无法保存 API Key，请解锁 iPhone 后重试。")
        }
    }
}

enum ModelAPITester {
    static func test(_ config: ModelAPIConfig) async throws -> String {
        guard let url = config.chatCompletionsURL else {
            throw GlideError("Base URL 无效，请填写完整的 https 地址。")
        }
        guard config.isComplete else {
            throw GlideError("请先填好 Base URL、模型名和 API Key。")
        }
        let body: [String: Any] = [
            "model": config.model.trimmingCharacters(in: .whitespacesAndNewlines),
            "messages": [["role": "user", "content": "ping"]],
            "temperature": 0]
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("Bearer " + config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines),
                         forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        try Task.checkCancellation()
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            throw GlideError("连接失败（HTTP \(status)），请检查 API Key、模型名和账户余额。")
        }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["choices"] != nil else {
            throw GlideError("已连通，但返回格式不是 OpenAI 兼容的 chat/completions。")
        }
        return "连接成功，\(config.providerName) 的 \(config.model) 可用。"
    }
}

struct ModelProviderSettings: View {
    @State private var providerID: String
    @State private var baseURL: String
    @State private var model: String
    @State private var apiKey: String
    @State private var supportsVision: Bool
    @State private var status = ""
    @State private var testing = false

    init() {
        let config = ModelAPIStore.load()
        _providerID = State(initialValue: config.providerID)
        _baseURL = State(initialValue: config.baseURL)
        _model = State(initialValue: config.model)
        _apiKey = State(initialValue: config.apiKey)
        _supportsVision = State(initialValue: config.supportsVision)
    }

    private var preset: ModelProviderPreset { ModelProviderPreset.named(providerID) }

    private var currentConfig: ModelAPIConfig {
        ModelAPIConfig(providerID: providerID, providerName: preset.name,
                       baseURL: baseURL, model: model, apiKey: apiKey,
                       supportsVision: providerID == ModelProviderPreset.deepseek.id ? false : supportsVision)
    }

    var body: some View {
        Form {
            Section {
                Picker("模型厂商", selection: $providerID) {
                    ForEach(ModelProviderPreset.all) { item in
                        Text(item.name).tag(item.id)
                    }
                }
                .onChange(of: providerID) { _, newValue in
                    let next = ModelProviderPreset.named(newValue)
                    if next.id != ModelProviderPreset.custom.id {
                        baseURL = next.defaultBaseURL
                        model = next.defaultModel
                    }
                    supportsVision = next.supportsVision
                    apiKey = ModelAPIStore.key(for: next.id)
                    status = ""
                }
            } footer: {
                Text("这是文字指令模式的模型接口，最多执行 3 步。实时语音仍需登录 ChatGPT 账号，DeepSeek 等厂商没有兼容的实时语音接口。")
            }
            Section("接口配置") {
                TextField("Base URL", text: $baseURL)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                TextField("模型名", text: $model)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                SecureField("API Key", text: $apiKey)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                    .privacySensitive()
                if providerID == ModelProviderPreset.deepseek.id {
                    Text("DeepSeek 的 deepseek-chat 不支持看图：每步只把本机 OCR 识别出的屏幕文字清单发给模型，不发送截图。")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    Toggle("模型支持看图", isOn: $supportsVision)
                    Text(supportsVision
                         ? "每步会把指令和一张完整截图发给该厂商。"
                         : "每步只发送本机 OCR 识别出的屏幕文字清单，不发送截图。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            Section {
                Button("保存配置") {
                    do {
                        try ModelAPIStore.save(currentConfig)
                        status = "已保存。API Key 只存在这台 iPhone 的钥匙串里。"
                    } catch {
                        status = error.localizedDescription
                    }
                }
                Button {
                    testing = true
                    status = "正在测试连接…"
                    Task { @MainActor in
                        do {
                            try ModelAPIStore.save(currentConfig)
                            status = try await ModelAPITester.test(currentConfig)
                        } catch {
                            status = error.localizedDescription
                        }
                        testing = false
                    }
                } label: {
                    HStack {
                        Text("测试连接")
                        Spacer()
                        if testing { ProgressView() }
                    }
                }
                .disabled(testing || !currentConfig.isComplete)
                if !status.isEmpty {
                    Text(status).font(.subheadline)
                }
            } footer: {
                Text("接口需兼容 OpenAI 的 chat/completions。API 调用可能产生厂商费用，请只在非敏感测试界面使用。")
            }
        }
        .navigationTitle("模型 API")
        .navigationBarTitleDisplayMode(.inline)
    }
}
