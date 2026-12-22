import Foundation

/// Gemini Live API bilan WebSocket ulanishi.
/// Hujjat: https://ai.google.dev/gemini-api/docs/live-api/get-started-websocket
@MainActor
final class GeminiLiveClient {
    enum Event {
        case ready
        case audio(Data)               // 24 kHz, 16-bit, mono PCM
        case userText(String)
        case assistantText(String)
        case interrupted
        case turnComplete
        case reconnecting
        case failed(String)
    }

    struct Config {
        var apiKey: String
        var model: String
        var systemPrompt: String
    }

    var onEvent: ((Event) -> Void)?

    private var config: Config?
    private var socket: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var resumeHandle: String?
    private var attempts = 0
    private var isReady = false
    private var pendingVideo = false

    func connect(_ config: Config) {
        disconnect()
        self.config = config
        attempts = 0
        resumeHandle = nil
        open()
    }

    func disconnect() {
        config = nil
        reconnectTask?.cancel()
        reconnectTask = nil
        closeSocket()
    }

    // MARK: - Yuborish

    func sendAudio(_ pcm16k: Data) {
        guard isReady else { return }
        send(["realtimeInput": ["audio": [
            "data": pcm16k.base64EncodedString(), "mimeType": "audio/pcm;rate=16000",
        ]]])
    }

    /// Sekundiga ko'pi bilan 1 kadr. Oldingisi hali ketmagan bo'lsa, tashlab yuboriladi.
    func sendFrame(_ jpeg: Data) {
        guard isReady, !pendingVideo else { return }
        pendingVideo = true
        send(["realtimeInput": ["video": [
            "data": jpeg.base64EncodedString(), "mimeType": "image/jpeg",
        ]]]) { [weak self] in self?.pendingVideo = false }
    }

    func sendText(_ text: String) {
        guard isReady else { return }
        send(["realtimeInput": ["text": text]])
    }

    /// Mikrofon o'chirilganda serverdagi qolgan ovozni yakunlaydi.
    func endAudioStream() {
        guard isReady else { return }
        send(["realtimeInput": ["audioStreamEnd": true]])
    }

    // MARK: - Ulanish

    private func open() {
        guard let config else { return }
        var parts = URLComponents()
        parts.scheme = "wss"
        parts.host = "generativelanguage.googleapis.com"
        parts.path = "/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent"
        parts.queryItems = [URLQueryItem(name: "key", value: config.apiKey)]
        guard let url = parts.url else {
            onEvent?(.failed("API kalit noto'g'ri yozilgan."))
            return
        }

        let task = URLSession.shared.webSocketTask(with: url)
        task.maximumMessageSize = 16 * 1024 * 1024
        socket = task
        task.resume()

        var resumption: [String: Any] = [:]
        if let resumeHandle { resumption["handle"] = resumeHandle }
        send(["setup": [
            "model": "models/\(config.model)",
            "generationConfig": ["responseModalities": ["AUDIO"]],
            "systemInstruction": ["parts": [["text": config.systemPrompt]]],
            "inputAudioTranscription": [String: Any](),
            "outputAudioTranscription": [String: Any](),
            // Video bilan sessiya aks holda 2 daqiqada tugaydi.
            "contextWindowCompression": ["slidingWindow": [String: Any]()],
            "sessionResumption": resumption,
        ]])

        receiveTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    let message = try await task.receive()
                    guard let self, self.socket === task else { return }
                    self.handle(message)
                } catch {
                    guard let self, self.socket === task, !Task.isCancelled else { return }
                    self.handleDrop(task: task, error: error)
                    return
                }
            }
        }
    }

    private func closeSocket() {
        isReady = false
        pendingVideo = false
        receiveTask?.cancel()
        receiveTask = nil
        let old = socket
        socket = nil
        old?.cancel(with: .normalClosure, reason: nil)
    }

    private func handleDrop(task: URLSessionWebSocketTask, error: Error) {
        let code = task.closeCode.rawValue
        let reason = task.closeReason.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        closeSocket()

        // 1007/1008: kalit, model yoki limit xatosi. Qayta urinish foyda bermaydi.
        if (code == 1007 || code == 1008) && resumeHandle == nil {
            onEvent?(.failed(reason.isEmpty ? "Gemini ulanishni rad etdi (\(code))." : "Gemini: \(reason)"))
            return
        }
        if code == 1007 || code == 1008 { resumeHandle = nil }

        attempts += 1
        guard attempts <= 5 else {
            onEvent?(.failed(reason.isEmpty ? "Internet uzildi: \(error.localizedDescription)" : "Gemini: \(reason)"))
            return
        }
        scheduleReconnect(after: Double(min(attempts, 4)))
    }

    private func scheduleReconnect(after seconds: Double) {
        onEvent?(.reconnecting)
        reconnectTask?.cancel()
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.open()
        }
    }

    // MARK: - Qabul qilish

    private func handle(_ message: URLSessionWebSocketTask.Message) {
        let data: Data
        switch message {
        case .data(let value): data = value
        case .string(let value): data = Data(value.utf8)
        @unknown default: return
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }

        if json["setupComplete"] != nil {
            isReady = true
            attempts = 0
            onEvent?(.ready)
        }
        if let update = json["sessionResumptionUpdate"] as? [String: Any],
           update["resumable"] as? Bool == true,
           let handle = update["newHandle"] as? String {
            resumeHandle = handle
        }
        if let content = json["serverContent"] as? [String: Any] {
            handleContent(content)
        }
        if json["goAway"] != nil {
            // Server ulanishni yopmoqchi: suhbatni saqlab, yangisini ochamiz.
            closeSocket()
            scheduleReconnect(after: 0.1)
        }
    }

    private func handleContent(_ content: [String: Any]) {
        if content["interrupted"] as? Bool == true { onEvent?(.interrupted) }
        if let text = (content["inputTranscription"] as? [String: Any])?["text"] as? String {
            onEvent?(.userText(text))
        }
        if let text = (content["outputTranscription"] as? [String: Any])?["text"] as? String {
            onEvent?(.assistantText(text))
        }
        let parts = (content["modelTurn"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
        for part in parts {
            if let inline = part["inlineData"] as? [String: Any],
               let base64 = inline["data"] as? String,
               let audio = Data(base64Encoded: base64) {
                onEvent?(.audio(audio))
            }
        }
        if content["turnComplete"] as? Bool == true { onEvent?(.turnComplete) }
    }

    private func send(_ object: [String: Any], completion: (@MainActor () -> Void)? = nil) {
        guard let socket,
              let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8) else {
            completion?()
            return
        }
        socket.send(.string(text)) { _ in
            // Xato bo'lsa, receive() ham xato beradi va qayta ulanish o'sha yerda bo'ladi.
            if let completion { Task { @MainActor in completion() } }
        }
    }
}
