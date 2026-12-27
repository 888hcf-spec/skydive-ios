import SwiftUI
import CellUse

struct GlidePanel: View {
    let model: ProbeModel
    var defaultVision = false
    @State private var vision: Bool
    init(model: ProbeModel, defaultVision: Bool = false) {
        self.model = model
        self.defaultVision = defaultVision
        _vision = State(initialValue: defaultVision)
    }
    @State private var command = "向下滚动"
    @State private var config = ModelAPIStore.load()
    @State private var speechConfig = SpeechAPIStore.load()
    @State private var confirm = false
    @State private var voice = VoiceInputController()
    @AppStorage("skydive.voice.speak") private var speakResults = true
    @FocusState private var editing: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("控制模式", selection: $vision) {
                Text("本地").tag(false)
                Text("模型 API（文字）").tag(true)
            }.pickerStyle(.segmented)
            Text("要我做什么？").font(.title2.bold())
            TextField("输入或口述指令", text: $command, axis: .vertical)
                .lineLimit(1...4).focused($editing).textFieldStyle(.roundedBorder)
            HStack(spacing: 12) {
                Button {
                    editing = false
                    voice.toggle { text in
                        command = text
                        if vision && config.isComplete && model.canArmControlDemo {
                            confirm = true
                        }
                    }
                } label: {
                    Label(voice.isListening ? "停止并使用识别结果"
                          : voice.isRecording ? "停止并云端识别"
                          : voice.isTranscribing ? "识别中…" : "语音输入",
                          systemImage: voice.isListening || voice.isRecording ? "stop.circle.fill" : "mic.fill")
                }
                .buttonStyle(.bordered)
                .tint(voice.isListening || voice.isRecording ? .red : nil)
                .disabled(voice.isTranscribing)
                Toggle("播报结果", isOn: $speakResults)
                    .fixedSize()
            }
            if voice.isListening || voice.isRecording {
                Text(voice.transcript.isEmpty ? (voice.isRecording ? "正在录音…" : "正在聆听…") : "识别中：\(voice.transcript)")
                    .foregroundStyle(.secondary)
                if !voice.message.isEmpty {
                    Text(voice.message).foregroundStyle(.secondary)
                }
            } else if !voice.message.isEmpty {
                Text(voice.message).foregroundStyle(.secondary)
            }
            Text(speechConfig.mode == .cloud
                 ? "语音模式是「语音转文字 + 模型执行」，不是 ChatGPT 实时语音。当前用云端识别（\(speechConfig.providerName)）：录音上传识别，需联网，按厂商计费；文字再送入上面的文字模式执行。"
                 : "语音模式是「语音转文字 + 模型执行」，不是 ChatGPT 实时语音。当前用 iOS 原生识别，设备支持时在本机完成；文字再送入上面的文字模式执行。")
                .font(.footnote).foregroundStyle(.secondary)
            NavigationLink {
                SpeechProviderSettings()
                    .onDisappear { speechConfig = SpeechAPIStore.load() }
            } label: {
                HStack {
                    Label("语音识别 API 设置", systemImage: "waveform")
                    Spacer()
                    Text(speechConfig.mode == .cloud ? "云端 · \(speechConfig.providerName)" : "iOS 原生")
                        .foregroundStyle(.secondary).lineLimit(1)
                }
            }
            if vision {
                NavigationLink {
                    ModelProviderSettings()
                        .onDisappear { config = ModelAPIStore.load() }
                } label: {
                    HStack {
                        Label("模型 API 设置", systemImage: "key")
                        Spacer()
                        Text("\(config.providerName) · \(config.model)")
                            .foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                if !config.isComplete {
                    Text("尚未配置完整的模型 API，请先在上面的设置里填好厂商、模型名和 API Key。")
                        .foregroundStyle(.red)
                }
                Text(config.supportsVision
                     ? "文字模式，最多 3 步。每步把指令和一张完整截图发给 \(config.providerName)，可能产生 API 费用。只在非敏感测试界面使用，点击可能不准。实时语音仍需登录 ChatGPT 账号。"
                     : "文字模式，最多 3 步。每步只把指令和本机 OCR 识别出的屏幕文字清单发给 \(config.providerName)，不发送截图，可能产生 API 费用。只在非敏感测试界面使用，点击可能不准。实时语音仍需登录 ChatGPT 账号。")
            } else {
                HStack {
                    ForEach(["向下滚动", "点击通用", "输入 Hello"], id: \.self) { sample in
                        Button(sample) { command = sample }.buttonStyle(.bordered).controlSize(.small)
                    }
                }
                Text("可以说「向上滚动 / 向下滚动」、「点击」加一个唯一的可见文字标签，或「输入」加文字。输入只接受最多 32 个可打印 ASCII 字符。本地模式下截图只留在这台 iPhone 上。")
            }
            Text("先准备好目标 App。开始后在 4 秒内切换过去，回到这里可停止。")
                .font(.callout.bold())
            if let run = model.agentRun {
                Text("\(run.report.runner.status.rawValue.capitalized) · 已接受 \(run.report.runner.acceptedInputCount) 次输入").bold()
                if let reason = run.report.runner.stopReason { Text(reason) }
                Text(model.glideStatus)
                Text("关闭此面板并重新连接后可运行下一个任务。")
            } else {
                Button {
                    editing = false
                    confirm = true
                } label: {
                    Label("开始任务", systemImage: "play.fill").frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(!model.canArmControlDemo || (vision ? !config.isComplete || command.isEmpty : GlideCommand.local(command) == nil && LabelAgent.label(command) == nil))
                if !model.canArmControlDemo { Text("请回到手机设置完成连接。").foregroundStyle(.secondary) }
            }
        }
        .font(.subheadline)
        .padding().background(.indigo.opacity(0.07), in: RoundedRectangle(cornerRadius: 22))
        .onAppear { config = ModelAPIStore.load(); speechConfig = SpeechAPIStore.load() }
        .onChange(of: model.glideStatus) { _, status in
            if speakResults && !status.isEmpty { VoiceSpeaker.shared.speak(status) }
        }
        .onDisappear { VoiceSpeaker.shared.stop() }
        .confirmationDialog(vision ? "把屏幕信息发给 \(config.providerName) 并允许最多 3 步操作？" : "允许在下一个 App 里执行一步操作？", isPresented: $confirm, titleVisibility: .visible) {
            Button("开始并切换 App") {
                model.armGlide(goal: command, config: vision ? config : nil)
            }
        }
    }
}
