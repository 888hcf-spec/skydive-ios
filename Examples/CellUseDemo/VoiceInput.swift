import AVFoundation
import Foundation
import Speech

// 免 GPT 语音模式：语音识别转文字，再送入文字 Agent 循环。
// 默认 iOS 原生识别；也可在「语音识别 API」设置里切换为云端识别
// （OpenAI 兼容 /audio/transcriptions，见 SpeechProvider.swift）。
// 这不是 ChatGPT 实时语音；ChatGPT 路径原样保留，两者互不影响。
@MainActor @Observable final class VoiceInputController {
    enum State { case idle, listening, recording, transcribing, denied, unavailable }
    private(set) var state: State = .idle
    private(set) var transcript = ""
    private(set) var message = ""

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var recorder: AVAudioRecorder?
    private var recordingURL: URL?
    private var doubaoSession: DoubaoSpeechSession?
    private var onFinish: ((String) -> Void)?

    var isListening: Bool { state == .listening }
    var isRecording: Bool { state == .recording }
    var isTranscribing: Bool { state == .transcribing }

    func toggle(onFinish: @escaping (String) -> Void) {
        if isTranscribing { return }
        if isListening {
            stop()
        } else if isRecording {
            if doubaoSession != nil {
                finishDoubao()
            } else {
                stopRecordingAndTranscribe()
            }
        } else {
            self.onFinish = onFinish
            if SpeechAPIStore.load().mode == .cloud {
                Task { await startRecording() }
            } else {
                Task { await start() }
            }
        }
    }

    private func start() async {
        guard let recognizer, recognizer.isAvailable else {
            state = .unavailable
            message = "语音识别不可用，请直接打字输入指令。"
            return
        }
        let speechStatus = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
        guard speechStatus == .authorized else {
            state = .denied
            message = "语音识别权限被拒绝，请在「设置」里允许，或直接打字输入指令。"
            return
        }
        guard await AVAudioApplication.requestRecordPermission() else {
            state = .denied
            message = "麦克风权限被拒绝，请在「设置」里允许，或直接打字输入指令。"
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement)
            try session.setActive(true)
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            if recognizer.supportsOnDeviceRecognition {
                request.requiresOnDeviceRecognition = true
            }
            self.request = request
            transcript = ""
            message = recognizer.supportsOnDeviceRecognition
                ? "正在聆听（设备端识别），说完点停止。"
                : "正在聆听，说完点停止。"
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            nonisolated(unsafe) let capturedRequest = request
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                capturedRequest.append(buffer)
            }
            engine.prepare()
            try engine.start()
            state = .listening
            task = recognizer.recognitionTask(with: request) { [weak self] result, error in
                let text = result?.bestTranscription.formattedString
                let failed = error != nil
                Task { @MainActor in
                    guard let self, self.state == .listening else { return }
                    if let text, !text.isEmpty { self.transcript = text }
                    if failed { self.message = "识别中断，已保留识别到的文字，可直接打字修改。" }
                }
            }
        } catch {
            state = .unavailable
            message = "无法启动语音识别，请直接打字输入指令。"
            teardown()
        }
    }

    private func stop() {
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        teardown()
        state = .idle
        message = text.isEmpty ? "没有识别到文字，请重试或直接打字。" : "识别完成：\(text)"
        if !text.isEmpty { onFinish?(text) }
        onFinish = nil
    }

    // 云端识别：录音到临时 wav 文件（16kHz 单声道 PCM，Whisper 与
    // SenseVoice 都接受），停止后上传识别。识别文本走与原生模式完全
    // 相同的后续路径；失败如实报错，可退回打字或原生模式。
    private func startRecording() async {
        let config = SpeechAPIStore.load()
        if config.isDoubao {
            await startDoubao(config: config)
            return
        }
        guard config.isComplete else {
            state = .unavailable
            message = "语音识别 API 尚未配置完整，请在「语音识别 API」设置里填好厂商、模型名和 API Key，或切回 iOS 原生识别。"
            onFinish = nil
            return
        }
        guard await AVAudioApplication.requestRecordPermission() else {
            state = .denied
            message = "麦克风权限被拒绝，请在「设置」里允许，或直接打字输入指令。"
            onFinish = nil
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement)
            try session.setActive(true)
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("skydive-speech-\(UUID().uuidString).wav")
            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatLinearPCM),
                AVSampleRateKey: 16000,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false]
            let recorder = try AVAudioRecorder(url: url, settings: settings)
            guard recorder.prepareToRecord(), recorder.record() else {
                throw GlideError("无法开始录音")
            }
            self.recorder = recorder
            recordingURL = url
            transcript = ""
            message = "正在录音（云端识别：\(config.providerName)），说完点停止。"
            state = .recording
        } catch {
            state = .unavailable
            message = "无法开始录音，请重试或直接打字输入指令。"
            cleanupRecording()
            onFinish = nil
        }
    }

    private func stopRecordingAndTranscribe() {
        guard let url = recordingURL else {
            state = .idle
            onFinish = nil
            return
        }
        recorder?.stop()
        recorder = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        let config = SpeechAPIStore.load()
        state = .transcribing
        message = "正在云端识别（\(config.providerName)）…"
        Task { @MainActor in
            defer {
                try? FileManager.default.removeItem(at: url)
                recordingURL = nil
            }
            do {
                let text = try await SpeechTranscriber.transcribe(fileURL: url, config: config)
                state = .idle
                if text.isEmpty {
                    message = "没有识别到文字，请重试或直接打字。"
                } else {
                    transcript = text
                    message = "识别完成：\(text)"
                    onFinish?(text)
                }
            } catch {
                state = .unavailable
                message = error.localizedDescription
            }
            onFinish = nil
        }
    }

    // 豆包流式识别：边录边发，临时文本实时显示；停止后等末包，
    // 最终文本走与原生模式完全相同的后续路径。
    private func startDoubao(config: SpeechAPIConfig) async {
        guard config.isComplete else {
            state = .unavailable
            message = "豆包识别尚未配置完整，请在「语音识别 API」设置里填好 API Key 和资源 ID，或切回 iOS 原生识别。"
            onFinish = nil
            return
        }
        let session = DoubaoSpeechSession(config: config)
        doubaoSession = session
        transcript = ""
        message = "正在连接豆包识别…"
        state = .recording
        do {
            try await session.start { [weak self] interim in
                Task { @MainActor in
                    guard let self, self.isRecording else { return }
                    self.transcript = interim
                }
            }
            message = "正在录音（豆包流式识别），说完点停止。"
        } catch {
            doubaoSession = nil
            session.cancel()
            state = error.localizedDescription.contains("权限") ? .denied : .unavailable
            message = error.localizedDescription
            onFinish = nil
        }
    }

    private func finishDoubao() {
        guard let session = doubaoSession else {
            state = .idle
            onFinish = nil
            return
        }
        doubaoSession = nil
        state = .transcribing
        message = "正在完成豆包识别…"
        Task { @MainActor in
            do {
                let text = try await session.finish()
                state = .idle
                if text.isEmpty {
                    message = "没有识别到文字，请重试或直接打字。"
                } else {
                    transcript = text
                    message = "识别完成：\(text)"
                    onFinish?(text)
                }
            } catch {
                state = .unavailable
                message = error.localizedDescription
            }
            onFinish = nil
        }
    }

    private func cleanupRecording() {
        recorder?.stop()
        recorder = nil
        if let url = recordingURL {
            try? FileManager.default.removeItem(at: url)
            recordingURL = nil
        }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func teardown() {
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.finish()
        request = nil
        task = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

// 中文语音播报 Agent 的状态与结果，可在界面开关。
@MainActor final class VoiceSpeaker {
    static let shared = VoiceSpeaker()
    private let synthesizer = AVSpeechSynthesizer()

    func speak(_ text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        synthesizer.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: clean)
        utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        utterance.rate = 0.52
        synthesizer.speak(utterance)
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
    }
}
