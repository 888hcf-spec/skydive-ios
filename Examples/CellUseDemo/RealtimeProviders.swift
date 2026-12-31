import Foundation
import Security
import SwiftUI

// 多厂商实时语音配置（build 83）：豆包 / OpenAI / 通义千问 /
// Gemini / 自定义（OpenAI Realtime 兼容）。Key 只存钥匙串
// （WhenUnlockedThisDeviceOnly），不进 UserDefaults、不进日志。
// 协议要点 2026-12-31 按各厂商官方文档核对，未用真实 Key 在线验证。

enum RealtimeProviderKind: String, CaseIterable, Identifiable {
    case doubao
    case openai
    case qwen
    case gemini
    case custom

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .doubao: return "豆包（火山引擎）"
        case .openai: return "OpenAI"
        case .qwen: return "通义千问（百炼）"
        case .gemini: return "Google Gemini"
        case .custom: return "自定义（OpenAI 兼容）"
        }
    }

    var defaultModel: String {
        switch self {
        case .doubao: return "1.3.0.0"
        case .openai: return "gpt-realtime-2.1"
        case .qwen: return "qwen3.8-omni-flash-realtime"
        case .gemini: return "gemini-live-1"
        case .custom: return ""
        }
    }

    // 上行采样率：豆包/通义/Gemini 16kHz，OpenAI 兼容 24kHz。
    var inputSampleRate: Int {
        switch self {
        case .openai, .custom: return 24000
        case .doubao, .qwen, .gemini: return 16000
        }
    }

    var hint: String {
        switch self {
        case .doubao:
            return "需在火山引擎开通「豆包实时音视频通话模型」并有分钟额度，约 0.2 元/分钟。"
        case .openai:
            return "填 OpenAI API Key，按 Realtime API 用量计费。"
        case .qwen:
            return "填阿里云百炼 DashScope API Key；新款模型需业务空间专属域名，可在下方填自定义地址。"
        case .gemini:
            return "填 Google AI Studio 的 Gemini API Key。"
        case .custom:
            return "填 OpenAI Realtime 兼容服务的 wss 地址和 Key。"
        }
    }
}

struct RealtimeConfig {
    var kind: RealtimeProviderKind
    var model: String
    var customURL: String

    var providerName: String { kind.displayName }
    var isComplete: Bool {
        if kind == .custom && customURL.trimmingCharacters(in: .whitespaces).isEmpty {
            return false
        }
        return !RealtimeStore.key(for: kind)
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

enum RealtimeStore {
    private static var service: String {
        (Bundle.main.bundleIdentifier ?? "skydive") + ".realtimeapi"
    }

    static func load() -> RealtimeConfig {
        let defaults = UserDefaults.standard
        let kind = RealtimeProviderKind(
            rawValue: defaults.string(forKey: "realtime.kind") ?? "") ?? .doubao
        return config(for: kind)
    }

    static func config(for kind: RealtimeProviderKind) -> RealtimeConfig {
        let defaults = UserDefaults.standard
        let model = defaults.string(forKey: "realtime.model." + kind.rawValue)
        let url = defaults.string(forKey: "realtime.url." + kind.rawValue) ?? ""
        return RealtimeConfig(kind: kind,
                              model: (model?.isEmpty == false) ? model! : kind.defaultModel,
                              customURL: url)
    }

    // 先写钥匙串成功再写 UserDefaults，避免半保存状态。
    static func save(_ config: RealtimeConfig, key: String) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            try writeKey(trimmed, for: config.kind)
        }
        let defaults = UserDefaults.standard
        defaults.set(config.kind.rawValue, forKey: "realtime.kind")
        defaults.set(config.model, forKey: "realtime.model." + config.kind.rawValue)
        defaults.set(config.customURL, forKey: "realtime.url." + config.kind.rawValue)
    }

    static func key(for kind: RealtimeProviderKind) -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: kind.rawValue,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess, let data = item as? Data,
           let value = String(data: data, encoding: .utf8) {
            return value
        }
        // 豆包迁移：旧版 Key 存在语音识别 API 的钥匙串里，自动沿用。
        if kind == .doubao {
            return SpeechAPIStore.key(for: SpeechProviderPreset.doubao.id)
        }
        return ""
    }

    private static func writeKey(_ key: String, for kind: RealtimeProviderKind) throws {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: kind.rawValue,
        ]
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = Data(key.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw GlideError("保存 API Key 失败，请解锁 iPhone 后重试。")
        }
    }
}

// 与首页同一套设计语言：ink/blue/浅蓝渐变/渐变主胶囊/白次胶囊。
enum SkydiveTheme {
    static let ink = Color(red: 0.09, green: 0.16, blue: 0.26)
    static let blue = Color(red: 0.14, green: 0.35, blue: 0.88)
    static var background: LinearGradient {
        LinearGradient(colors: [Color(red: 0.88, green: 0.94, blue: 1),
                                Color(red: 0.98, green: 0.99, blue: 1)],
                       startPoint: .top, endPoint: .bottom)
    }
}

struct PrimaryCapsuleLabel: ViewModifier {
    var destructive = false
    func body(content: Content) -> some View {
        content
            .font(.headline)
            .foregroundStyle(.white)
            .padding(.horizontal, 20)
            .padding(.vertical, 15)
            .frame(maxWidth: .infinity, minHeight: 60)
            .background {
                Capsule()
                    .fill(LinearGradient(
                        colors: destructive
                            ? [Color(red: 0.85, green: 0.17, blue: 0.23),
                               Color(red: 0.72, green: 0.08, blue: 0.17)]
                            : [Color(red: 0.07, green: 0.42, blue: 0.92),
                               SkydiveTheme.blue,
                               Color(red: 0.18, green: 0.23, blue: 0.78)],
                        startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(Capsule().strokeBorder(.white.opacity(0.24), lineWidth: 1))
                    .shadow(color: (destructive ? Color.red : SkydiveTheme.blue)
                        .opacity(0.20), radius: 14, y: 7)
            }
            .contentShape(Capsule())
    }
}

struct SecondaryCapsuleLabel: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(SkydiveTheme.ink)
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(.white.opacity(0.85), in: Capsule())
            .contentShape(Capsule())
    }
}

extension View {
    func primaryCapsule(destructive: Bool = false) -> some View {
        modifier(PrimaryCapsuleLabel(destructive: destructive))
    }
    func secondaryCapsule() -> some View {
        modifier(SecondaryCapsuleLabel())
    }
}

// MARK: - 实时语音 API 设置

struct RealtimeProviderSettings: View {
    @State private var config = RealtimeStore.load()
    @State private var keyInput = ""
    @State private var status = ""

    var body: some View {
        Form {
            Section {
                Picker("厂商", selection: $config.kind) {
                    ForEach(RealtimeProviderKind.allCases) { kind in
                        Text(kind.displayName).tag(kind)
                    }
                }
                .onChange(of: config.kind) { _, kind in
                    config = RealtimeStore.config(for: kind)
                    keyInput = ""
                    status = ""
                }
                TextField("模型名", text: $config.model)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                if config.kind == .custom || config.kind == .qwen {
                    TextField(config.kind == .custom
                              ? "wss 地址（必填）" : "自定义 wss 地址（可选）",
                              text: $config.customURL)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                }
                SecureField(hasSavedKey ? "API Key（已保存，留空不改）" : "API Key",
                            text: $keyInput)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
            } footer: {
                Text(config.kind.hint + " Key 只保存在这台 iPhone 的钥匙串里。")
            }
            Section {
                Button("保存") { save() }
                if !status.isEmpty {
                    Text(status).font(.subheadline)
                        .foregroundStyle(SkydiveTheme.ink.opacity(0.73))
                }
            }
        }
        .tint(SkydiveTheme.blue)
        .navigationTitle("实时语音 API")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var hasSavedKey: Bool {
        !RealtimeStore.key(for: config.kind).isEmpty
    }

    private func save() {
        let url = config.customURL.trimmingCharacters(in: .whitespaces)
        if !url.isEmpty {
            guard let parsed = URL(string: url), parsed.scheme == "wss" else {
                status = "地址无效：只支持 wss:// 加密地址。"
                return
            }
        }
        if config.kind == .custom && url.isEmpty {
            status = "自定义厂商必须填写 wss 地址。"
            return
        }
        do {
            try RealtimeStore.save(config, key: keyInput)
            keyInput = ""
            status = "已保存。回开始页点「开始实时语音」即可使用。"
        } catch {
            status = error.localizedDescription
        }
    }
}
