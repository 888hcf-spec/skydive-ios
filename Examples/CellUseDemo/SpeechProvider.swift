import Foundation
import Security
import SwiftUI

// 可配置语音识别 API：OpenAI 兼容的 /audio/transcriptions 接口。
// 默认仍用 iOS 原生识别；云端识别需联网和自备 API Key，按厂商计费。
// 识别文本与原生模式走完全相同的后续路径（填入指令、确认弹窗、
// 同一 Agent 循环与安全限制）。DeepSeek 本身没有语音转文字模型。
enum SpeechMode: String {
    case native
    case cloud
}

struct SpeechProviderPreset: Identifiable, Hashable {
    let id: String
    let name: String
    let defaultBaseURL: String
    let defaultModel: String

    // 豆包不是 OpenAI 兼容接口，走原生 WebSocket 协议
    // （见 DoubaoSpeech.swift）；model 字段存资源 ID。
    static let doubao = SpeechProviderPreset(
        id: "doubao", name: "豆包（火山引擎）",
        defaultBaseURL: "wss://openspeech.bytedance.com/api/v3/sauc/bigmodel_async",
        defaultModel: "volc.seedasr.sauc.duration")
    static let groq = SpeechProviderPreset(
        id: "groq", name: "Groq",
        defaultBaseURL: "https://api.groq.com/openai/v1",
        defaultModel: "whisper-large-v3-turbo")
    static let siliconFlow = SpeechProviderPreset(
        id: "siliconflow", name: "硅基流动 SiliconFlow",
        defaultBaseURL: "https://api.siliconflow.cn/v1",
        defaultModel: "FunAudioLLM/SenseVoiceSmall")
    static let openAI = SpeechProviderPreset(
        id: "openai", name: "OpenAI",
        defaultBaseURL: "https://api.openai.com/v1",
        defaultModel: "whisper-1")
    static let custom = SpeechProviderPreset(
        id: "custom", name: "自定义",
        defaultBaseURL: "", defaultModel: "")
    static let all: [SpeechProviderPreset] = [.doubao, .groq, .siliconFlow, .openAI, .custom]

    static func named(_ id: String) -> SpeechProviderPreset {
        all.first { $0.id == id } ?? .doubao
    }
}

struct SpeechAPIConfig: Sendable {
    var mode: SpeechMode
    var providerID: String
    var providerName: String
    var baseURL: String
    var model: String
    var apiKey: String

    var transcriptionsURL: URL? {
        var base = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        guard !base.isEmpty else { return nil }
        let full = base.hasSuffix("/audio/transcriptions") ? base : base + "/audio/transcriptions"
        guard let url = URL(string: full),
              let scheme = url.scheme, scheme == "https" || scheme == "http",
              url.host != nil else { return nil }
        return url
    }

    var isDoubao: Bool { providerID == SpeechProviderPreset.doubao.id }

    var isComplete: Bool {
        if isDoubao {
            // 豆包只需 API Key 与资源 ID（model 字段），地址有默认值。
            return !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return transcriptionsURL != nil
            && !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

// 非敏感配置存 UserDefaults；API Key 只存钥匙串（独立 service，
// 按厂商分 account），绝不写入仓库或日志。
enum SpeechAPIStore {
    private static let modeKey = "skydive.speech.mode"
    private static let providerKey = "skydive.speech.provider"
    private static let baseURLKey = "skydive.speech.baseURL"
    private static let modelKey = "skydive.speech.model"

    static func load() -> SpeechAPIConfig {
        let defaults = UserDefaults.standard
        let preset = SpeechProviderPreset.named(defaults.string(forKey: providerKey) ?? SpeechProviderPreset.doubao.id)
        return SpeechAPIConfig(
            mode: SpeechMode(rawValue: defaults.string(forKey: modeKey) ?? SpeechMode.native.rawValue) ?? .native,
            providerID: preset.id,
            providerName: preset.name,
            baseURL: defaults.string(forKey: baseURLKey) ?? preset.defaultBaseURL,
            model: defaults.string(forKey: modelKey) ?? preset.defaultModel,
            apiKey: key(for: preset.id))
    }

    static func save(_ config: SpeechAPIConfig) throws {
        let defaults = UserDefaults.standard
        defaults.set(config.mode.rawValue, forKey: modeKey)
        defaults.set(config.providerID, forKey: providerKey)
        defaults.set(config.baseURL, forKey: baseURLKey)
        defaults.set(config.model, forKey: modelKey)
        try writeKey(config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines), for: config.providerID)
    }

    private static func query(for providerID: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "Glide") + ".speechapi",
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

enum SpeechTranscriber {
    // 上传一段录音文件（wav）到 OpenAI 兼容的转写接口，返回识别文本。
    // 失败如实抛错，绝不伪造识别结果。
    static func transcribe(fileURL: URL, config: SpeechAPIConfig) async throws -> String {
        guard let url = config.transcriptionsURL else {
            throw GlideError("语音识别 Base URL 无效，请在「语音识别 API」设置里填写完整的 https 地址。")
        }
        guard config.isComplete else {
            throw GlideError("语音识别 API 尚未配置完整，请先填好厂商、模型名和 API Key，或切回 iOS 原生识别。")
        }
        let audio = try Data(contentsOf: fileURL)
        guard !audio.isEmpty else {
            throw GlideError("录音文件为空，请重试或直接打字。")
        }
        let boundary = "SkydiveSpeechBoundary" + UUID().uuidString
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\n".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".utf8))
            body.append(Data(value.utf8))
            body.append(Data("\r\n".utf8))
        }
        field("model", config.model.trimmingCharacters(in: .whitespacesAndNewlines))
        field("language", "zh")
        field("response_format", "json")
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"file\"; filename=\"speech.wav\"\r\n".utf8))
        body.append(Data("Content-Type: audio/wav\r\n\r\n".utf8))
        body.append(audio)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("Bearer " + config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines),
                         forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let (data, response) = try await URLSession.shared.data(for: request)
        try Task.checkCancellation()
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            throw GlideError("云端识别失败（HTTP \(status)），请检查 API Key、模型名和账户余额，或切回 iOS 原生识别。")
        }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let text = root["text"] as? String else {
            throw GlideError("已连通，但返回格式不是 OpenAI 兼容的转写结果（缺少 text 字段）。")
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct SpeechProviderSettings: View {
    @State private var mode: SpeechMode
    @State private var providerID: String
    @State private var baseURL: String
    @State private var model: String
    @State private var apiKey: String
    @State private var status = ""

    init() {
        let config = SpeechAPIStore.load()
        _mode = State(initialValue: config.mode)
        _providerID = State(initialValue: config.providerID)
        _baseURL = State(initialValue: config.baseURL)
        _model = State(initialValue: config.model)
        _apiKey = State(initialValue: config.apiKey)
    }

    private var preset: SpeechProviderPreset { SpeechProviderPreset.named(providerID) }

    private var currentConfig: SpeechAPIConfig {
        SpeechAPIConfig(mode: mode, providerID: providerID, providerName: preset.name,
                        baseURL: baseURL, model: model, apiKey: apiKey)
    }

    var body: some View {
        Form {
            Section {
                Picker("识别方式", selection: $mode) {
                    Text("iOS 原生识别").tag(SpeechMode.native)
                    Text("云端识别 API").tag(SpeechMode.cloud)
                }
            } footer: {
                Text("iOS 原生识别免费，设备支持时在本机完成。云端识别把录音上传到你选择的厂商识别，需联网和自备 API Key，按厂商计费；识别出的文字与原生模式走同样的确认和执行流程。DeepSeek 本身没有语音转文字模型。")
            }
            if mode == .cloud {
                Section {
                    Picker("识别厂商", selection: $providerID) {
                        ForEach(SpeechProviderPreset.all) { item in
                            Text(item.name).tag(item.id)
                        }
                    }
                    .onChange(of: providerID) { _, newValue in
                        let next = SpeechProviderPreset.named(newValue)
                        if next.id != SpeechProviderPreset.custom.id {
                            baseURL = next.defaultBaseURL
                            model = next.defaultModel
                        }
                        apiKey = SpeechAPIStore.key(for: next.id)
                        status = ""
                    }
                }
                Section("接口配置") {
                    if providerID == SpeechProviderPreset.doubao.id {
                        SecureField("API Key", text: $apiKey)
                            .autocorrectionDisabled().textInputAutocapitalization(.never)
                            .privacySensitive()
                        TextField("资源 ID", text: $model)
                            .autocorrectionDisabled().textInputAutocapitalization(.never)
                        TextField("服务地址（一般不用改）", text: $baseURL)
                            .autocorrectionDisabled().textInputAutocapitalization(.never)
                            .keyboardType(.URL)
                        Text("豆包走火山引擎原生流式识别协议，只需填 API Key。开通方式：火山引擎控制台 → 豆包语音 → 大模型流式语音识别，创建应用后在 API Key 管理里获取。资源 ID 默认是模型 2.0 小时版（volc.seedasr.sauc.duration），1.0 为 volc.bigasr.sauc.duration，按你开通的版本改。需联网，按厂商计费。开始页「豆包实时语音」复用同一把 API Key，但需另行在火山引擎开通「豆包实时音视频通话模型」，按分钟计费（约 0.2 元/分钟）。")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else {
                        TextField("Base URL", text: $baseURL)
                            .autocorrectionDisabled().textInputAutocapitalization(.never)
                            .keyboardType(.URL)
                        TextField("模型名", text: $model)
                            .autocorrectionDisabled().textInputAutocapitalization(.never)
                        SecureField("API Key", text: $apiKey)
                            .autocorrectionDisabled().textInputAutocapitalization(.never)
                            .privacySensitive()
                        Text("接口需兼容 OpenAI 的 /audio/transcriptions。录音以 wav 格式上传，识别语言固定中文。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            Section {
                Button("保存配置") {
                    do {
                        try SpeechAPIStore.save(currentConfig)
                        status = mode == .cloud && !currentConfig.isComplete
                            ? "已保存，但云端识别配置还不完整：请填好 Base URL、模型名和 API Key，否则语音输入会报错。"
                            : "已保存。API Key 只存在这台 iPhone 的钥匙串里。"
                    } catch {
                        status = error.localizedDescription
                    }
                }
                if !status.isEmpty {
                    Text(status).font(.subheadline)
                }
            }
        }
        .navigationTitle("语音识别 API")
        .navigationBarTitleDisplayMode(.inline)
    }
}
