import AVFoundation
import Foundation
import Speech

// 免 GPT 语音模式：iOS 原生语音识别转文字，再送入文字 Agent 循环。
// 这不是 ChatGPT 实时语音；ChatGPT 路径原样保留，两者互不影响。
@MainActor @Observable final class VoiceInputController {
    enum State { case idle, listening, denied, unavailable }
    private(set) var state: State = .idle
    private(set) var transcript = ""
    private(set) var message = ""

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var onFinish: ((String) -> Void)?

    var isListening: Bool { state == .listening }

    func toggle(onFinish: @escaping (String) -> Void) {
        if isListening {
            stop()
        } else {
            self.onFinish = onFinish
            Task { await start() }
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
