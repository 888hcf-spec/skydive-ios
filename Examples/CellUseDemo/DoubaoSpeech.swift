import AVFoundation
import Foundation

// 豆包（火山引擎）大模型流式语音识别：原生 WebSocket 二进制协议，
// 不是 OpenAI 兼容接口。协议要点按官方文档（docs.volcengine.com
// 大模型流式语音识别 API，2026-12-26 核实）：
// - 地址 wss://openspeech.bytedance.com/api/v3/sauc/bigmodel_async
// - 鉴权在建连 HTTP 头：X-Api-Key、X-Api-Resource-Id、
//   X-Api-Request-Id、X-Api-Connect-Id
// - 二进制帧：4 字节头 + 4 字节大端 payload 长度 + payload
// - 首帧 JSON 配置，音频帧 PCM 16kHz/16bit/单声道约 200ms 一包，
//   最后一包 flags=0b0010（负包）；响应帧 payload 为 JSON，
//   flags=0b0011 为末包；错误帧类型 0b1111。
// API Key 只从钥匙串读入内存，绝不写入仓库或日志。

enum DoubaoFrame {
    // 纯函数：组一帧。byte0=0x11（版本1、头长1），
    // byte1=(类型<<4)|flags，byte2=(序列化<<4)|压缩，byte3=保留。
    static func encode(type: UInt8, flags: UInt8, serialization: UInt8,
                       compression: UInt8, payload: Data) -> Data {
        var frame = Data()
        frame.append(0x11)
        frame.append((type << 4) | (flags & 0x0F))
        frame.append((serialization << 4) | (compression & 0x0F))
        frame.append(0)
        let length = UInt32(payload.count)
        frame.append(UInt8((length >> 24) & 0xFF))
        frame.append(UInt8((length >> 16) & 0xFF))
        frame.append(UInt8((length >> 8) & 0xFF))
        frame.append(UInt8(length & 0xFF))
        frame.append(payload)
        return frame
    }

    struct Decoded {
        var type: UInt8
        var flags: UInt8
        var sequence: Int32?
        var errorCode: UInt32?
        var payload: Data
    }

    // 纯函数：解一帧。flags&0x01 时头后有 4 字节 sequence 扩展；
    // 错误帧（类型 0b1111）头后先有 4 字节错误码；其后是
    // 4 字节大端 payload 长度与 payload。
    static func decode(_ data: Data) -> Decoded? {
        let bytes = [UInt8](data)
        guard bytes.count >= 8 else { return nil }
        let type = bytes[1] >> 4
        let flags = bytes[1] & 0x0F
        var offset = 4
        var sequence: Int32?
        var errorCode: UInt32?
        if type == 0x0F {
            guard bytes.count >= offset + 8 else { return nil }
            errorCode = readUInt32(bytes, at: offset)
            offset += 4
        } else if flags & 0x01 != 0 {
            guard bytes.count >= offset + 8 else { return nil }
            sequence = Int32(bitPattern: readUInt32(bytes, at: offset))
            offset += 4
        }
        guard bytes.count >= offset + 4 else { return nil }
        let length = Int(readUInt32(bytes, at: offset))
        offset += 4
        guard length >= 0, bytes.count >= offset + length else { return nil }
        return Decoded(type: type, flags: flags, sequence: sequence,
                       errorCode: errorCode,
                       payload: Data(bytes[offset..<(offset + length)]))
    }

    private static func readUInt32(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        (UInt32(bytes[offset]) << 24) | (UInt32(bytes[offset + 1]) << 16)
            | (UInt32(bytes[offset + 2]) << 8) | UInt32(bytes[offset + 3])
    }

    // 从响应 JSON 取识别文本：顶层 text，或 result.text，
    // 或 result.utterances 最后一项的 text。
    static func extractText(from payload: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: payload) as? [String: Any] else {
            return nil
        }
        if let text = root["text"] as? String, !text.isEmpty { return text }
        if let result = root["result"] as? [String: Any] {
            if let text = result["text"] as? String, !text.isEmpty { return text }
            if let utterances = result["utterances"] as? [[String: Any]],
               let last = utterances.last,
               let text = last["text"] as? String, !text.isEmpty { return text }
        }
        return nil
    }
}

final class DoubaoSpeechSession: @unchecked Sendable {
    private let config: SpeechAPIConfig
    private let engine = AVAudioEngine()
    private var socket: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private let sendQueue = DispatchQueue(label: "skydive.doubao.send")
    private var pendingAudio = Data()
    private let lock = NSLock()
    private var latestText = ""
    private var finalContinuation: CheckedContinuation<String, Error>?
    private var terminal: Result<String, Error>?
    private var finished = false
    private var onInterim: (@Sendable (String) -> Void)?

    init(config: SpeechAPIConfig) {
        self.config = config
    }

    func start(onInterim: @escaping @Sendable (String) -> Void) async throws {
        self.onInterim = onInterim
        guard await AVAudioApplication.requestRecordPermission() else {
            throw GlideError("麦克风权限被拒绝，请在「设置」里允许，或直接打字输入指令。")
        }
        let endpoint = config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: endpoint.isEmpty
            ? SpeechProviderPreset.doubao.defaultBaseURL : endpoint),
              url.scheme == "wss" || url.scheme == "ws" else {
            throw GlideError("豆包服务地址无效，请在「语音识别 API」设置里检查。")
        }
        var request = URLRequest(url: url)
        request.setValue(config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines),
                         forHTTPHeaderField: "X-Api-Key")
        request.setValue(config.model.trimmingCharacters(in: .whitespacesAndNewlines),
                         forHTTPHeaderField: "X-Api-Resource-Id")
        request.setValue(UUID().uuidString, forHTTPHeaderField: "X-Api-Request-Id")
        request.setValue(UUID().uuidString, forHTTPHeaderField: "X-Api-Connect-Id")
        let socket = URLSession.shared.webSocketTask(with: request)
        self.socket = socket
        socket.resume()

        let firstFrame: [String: Any] = [
            "user": ["uid": "skydive"],
            "audio": ["format": "pcm", "codec": "raw", "rate": 16000,
                      "bits": 16, "channel": 1],
            "request": ["model_name": "bigmodel", "enable_punc": true]]
        let payload = try JSONSerialization.data(withJSONObject: firstFrame)
        try await socket.send(.data(DoubaoFrame.encode(
            type: 0x01, flags: 0, serialization: 0x01, compression: 0, payload: payload)))

        receiveTask = Task { [weak self] in await self?.receiveLoop() }
        try startCapture()
    }

    private func startCapture() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement)
        try session.setActive(true)
        let input = engine.inputNode
        let inputFormat = input.outputFormat(forBus: 0)
        guard let outputFormat = AVAudioFormat(commonFormat: .pcmFormatInt16,
                                               sampleRate: 16000, channels: 1,
                                               interleaved: true),
              let converter = AVAudioConverter(from: inputFormat, to: outputFormat) else {
            throw GlideError("无法准备 16kHz 录音格式，请重试或直接打字。")
        }
        nonisolated(unsafe) let capturedConverter = converter
        nonisolated(unsafe) let capturedFormat = outputFormat
        input.installTap(onBus: 0, bufferSize: 4096, format: inputFormat) { [weak self] buffer, _ in
            guard let self else { return }
            let ratio = 16000.0 / buffer.format.sampleRate
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 1024
            guard let converted = AVAudioPCMBuffer(pcmFormat: capturedFormat,
                                                   frameCapacity: capacity) else { return }
            var error: NSError?
            nonisolated(unsafe) var fed = false
            capturedConverter.convert(to: converted, error: &error) { _, status in
                if fed {
                    status.pointee = .noDataNow
                    return nil
                }
                fed = true
                status.pointee = .haveData
                return buffer
            }
            guard error == nil, converted.frameLength > 0,
                  let channel = converted.int16ChannelData else { return }
            let byteCount = Int(converted.frameLength) * 2
            let data = Data(bytes: channel[0], count: byteCount)
            self.enqueueAudio(data)
        }
        engine.prepare()
        try engine.start()
    }

    private func enqueueAudio(_ data: Data) {
        sendQueue.async { [weak self] in
            guard let self else { return }
            pendingAudio.append(data)
            while pendingAudio.count >= 6400 {
                let packet = pendingAudio.prefix(6400)
                pendingAudio.removeFirst(6400)
                sendAudioPacket(Data(packet), flags: 0)
            }
        }
    }

    private func sendAudioPacket(_ payload: Data, flags: UInt8) {
        let frame = DoubaoFrame.encode(type: 0x02, flags: flags,
                                       serialization: 0, compression: 0, payload: payload)
        socket?.send(.data(frame)) { _ in }
    }

    private func receiveLoop() async {
        guard let socket else { return }
        while true {
            do {
                let message = try await socket.receive()
                guard case .data(let data) = message,
                      let frame = DoubaoFrame.decode(data) else { continue }
                if frame.type == 0x0F {
                    let detail = String(data: frame.payload, encoding: .utf8) ?? ""
                    fail(GlideError("豆包识别出错（错误码 \(frame.errorCode ?? 0)）：\(detail)"))
                    return
                }
                if let text = DoubaoFrame.extractText(from: frame.payload) {
                    lock.withLock { latestText = text }
                    onInterim?(text)
                }
                if frame.flags & 0x02 != 0 {
                    let text = lock.withLock { latestText }
                    succeed(text)
                    return
                }
            } catch {
                let (text, wasFinished) = lock.withLock { (latestText, finished) }
                if wasFinished && !text.isEmpty {
                    succeed(text)
                } else {
                    fail(GlideError("豆包识别连接中断，请检查网络和 API Key，或切回 iOS 原生识别。"))
                }
                return
            }
        }
    }

    // 点按停止：发最后一包（负包），等末包取最终文本，15 秒超时。
    func finish() async throws -> String {
        stopCapture()
        lock.withLock { finished = true }
        sendQueue.sync {
            let rest = pendingAudio
            pendingAudio = Data()
            sendAudioPacket(rest, flags: 0x02)
        }
        let early = lock.withLock { terminal }
        if let early {
            cleanup()
            return try early.get().trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let text = try await withCheckedThrowingContinuation { continuation in
            let existing: Result<String, Error>? = lock.withLock {
                if let terminal { return terminal }
                finalContinuation = continuation
                return nil
            }
            if let existing {
                continuation.resume(with: existing)
                return
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 15) { [weak self] in
                self?.fail(GlideError("豆包识别超时，请重试或直接打字。"))
            }
        }
        cleanup()
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func cancel() {
        stopCapture()
        cleanup()
    }

    private func stopCapture() {
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func cleanup() {
        receiveTask?.cancel()
        receiveTask = nil
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
    }

    private func succeed(_ text: String) {
        let continuation: CheckedContinuation<String, Error>? = lock.withLock {
            if terminal == nil { terminal = .success(text) }
            let pending = finalContinuation
            finalContinuation = nil
            return pending
        }
        continuation?.resume(returning: text)
    }

    private func fail(_ error: Error) {
        let continuation: CheckedContinuation<String, Error>? = lock.withLock {
            if terminal == nil { terminal = .failure(error) }
            let pending = finalContinuation
            finalContinuation = nil
            return pending
        }
        continuation?.resume(throwing: error)
    }
}
