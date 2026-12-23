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
        case toolCall(ToolCall)
        case toolCancelled([String])
        case reconnecting
        /// Kalit qo'shimcha imkoniyatlarni qabul qilmadi, ularsiz ulandik.
        case limited
        case failed(String)
    }

    struct Config {
        var apiKey: String
        var model: String
        var systemPrompt: String
        var voice = "Charon"
        /// Savollarni Claude'ga uzatish uchun vosita beriladi.
        var usesClaude = false
        var tools: [[String: Any]] = []
        var webSearch = false
        /// Gapdan keyin shuncha jimlik bo'lsa, gap tugadi deb hisoblanadi.
        var pauseMs = 1_300
        var endpoint = "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent"
    }

    static let claudeTool = "ask_claude"

    var onEvent: ((Event) -> Void)?

    private var config: Config?
    private var socket: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var setupTimer: Task<Void, Never>?
    private var resumeHandle: String?
    private var attempts = 0
    private var isReady = false
    private var pendingVideo = false
    /// Ulanish yo'q paytda aytilgan gap yo'qolmasligi uchun navbat, ko'pi bilan 8 soniya.
    private var waitingAudio: [Data] = []
    private var waitingBytes = 0
    /// Aloqa uzilganda tayyor bo'lgan natijalar.
    private var waitingResults: [String] = []
    private var farewell: Task<Void, Never>?
    /// Kimdir gapirayotgan yoki ish ketayotgan payt: rejali qayta ulanish kutib turadi.
    var isBusy: (() -> Bool)?
    /// false bo'lsa, qidiruv va til ko'rsatmalarisiz ulanamiz.
    private var fullFeatures = true

    /// Kalitni bepul tekshiradi: faqat modellar ro'yxatini so'raydi.
    static func checkKey(_ key: String) async throws {
        var request = URLRequest(
            url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models?pageSize=1")!, timeoutInterval: 15)
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        let (_, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            throw ClaudeClient.Failure(text: status == 429
                ? "Gemini limiti tugagan. Keyinroq urinib ko'ring."
                : "Gemini kaliti qabul qilinmadi (\(status)).")
        }
    }

    func connect(_ config: Config) {
        disconnect()
        self.config = config
        attempts = 0
        resumeHandle = nil
        fullFeatures = true
        open()
    }

    func disconnect() {
        config = nil
        waitingResults = []
        waitingAudio = []
        waitingBytes = 0
        reconnectTask?.cancel()
        reconnectTask = nil
        closeSocket()
    }

    // MARK: - Yuborish

    func sendAudio(_ pcm16k: Data) {
        guard isReady else {
            guard config != nil else { return }
            waitingAudio.append(pcm16k)
            waitingBytes += pcm16k.count
            while waitingBytes > 8 * 32_000, !waitingAudio.isEmpty { waitingBytes -= waitingAudio.removeFirst().count }
            return
        }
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

    func sendToolResponse(id: String, name: String, result: String) {
        guard isReady else {
            waitingResults.append("[NATIJA] \(name): \(result)")
            return
        }
        send(["toolResponse": ["functionResponses": [
            ["id": id, "name": name, "response": ["result": result]],
        ]]])
    }

    /// Mikrofon o'chirilganda serverdagi qolgan ovozni yakunlaydi.
    func endAudioStream() {
        guard isReady else { return }
        send(["realtimeInput": ["audioStreamEnd": true]])
    }

    // MARK: - Ulanish

    private func open() {
        guard let config else { return }
        var parts = URLComponents(string: config.endpoint)
        parts?.queryItems = [URLQueryItem(name: "key", value: config.apiKey)]
        guard let url = parts?.url else {
            onEvent?(.failed("Gemini kaliti noto'g'ri yozilgan."))
            return
        }

        let task = URLSession.shared.webSocketTask(with: url)
        task.maximumMessageSize = 16 * 1024 * 1024
        socket = task
        task.resume()

        send(["setup": Self.setup(config, handle: resumeHandle, full: fullFeatures)])
        setupTimer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 12_000_000_000)
            guard let self, !Task.isCancelled, self.socket === task, !self.isReady else { return }
            self.handleDrop(task: task, error: URLError(.timedOut))
        }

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

    static func setup(_ config: Config, handle: String?, full: Bool = true) -> [String: Any] {
        var setup: [String: Any] = [
            "model": "models/\(config.model)",
            "generationConfig": [
                "responseModalities": ["AUDIO"],
                "speechConfig": ["voiceConfig": ["prebuiltVoiceConfig": ["voiceName": config.voice]]],
            ] as [String: Any],
            "systemInstruction": ["parts": [["text": config.systemPrompt]]],
            "inputAudioTranscription": full ? ["languageCodes": ["uz", "ru", "en"]] : [String: [String]](),
            "outputAudioTranscription": [String: Any](),
            // Odam o'ylab to'xtasa ham gapi bo'linmasin: oxirigacha eshitamiz.
            "realtimeInputConfig": ["automaticActivityDetection": [
                "endOfSpeechSensitivity": "END_SENSITIVITY_LOW",
                // "Ha", "bo'ldi" kabi qisqa so'zlar ham eshitilsin.
                "prefixPaddingMs": 80,
                "silenceDurationMs": config.pauseMs,
            ] as [String: Any]],
            // Video bilan sessiya aks holda 2 daqiqada tugaydi.
            "contextWindowCompression": ["slidingWindow": [String: Any]()],
            "sessionResumption": handle.map { ["handle": $0] } ?? [String: String](),
        ]
        var functions = config.tools
        if config.usesClaude {
            functions.append([
                "name": claudeTool,
                "description": "Asks a stronger expert model that also sees the current camera photo and can search the web. Returns the answer to read aloud.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": ["question": [
                        "type": "STRING",
                        "description": "Everything the user asked in this turn, complete and in their own language, with any context needed to answer it.",
                    ]],
                    "required": ["question"],
                ] as [String: Any],
            ])
        }
        // 3.1 faqat ketma-ket chaqiradi va bu maydonni tanimaydi.
        if config.model.contains("3.8") {
            functions = functions.map { $0.merging(["behavior": "BLOCKING"]) { $1 } }
        }
        var tools: [[String: Any]] = []
        if config.webSearch && full { tools.append(["googleSearch": [String: Any]()]) }
        if !functions.isEmpty { tools.append(["functionDeclarations": functions]) }
        if !tools.isEmpty { setup["tools"] = tools }
        return setup
    }

    private func closeSocket() {
        setupTimer?.cancel()
        setupTimer = nil
        farewell?.cancel()
        farewell = nil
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
        let wasReady = isReady
        closeSocket()

        // Ba'zi kalit va modellar qidiruvni qabul qilmaydi. Suhbat baribir ishlasin.
        let badKey = reason.localizedCaseInsensitiveContains("api key")
        if !wasReady, fullFeatures, !badKey, (1007...1011).contains(code) {
            fullFeatures = false
            onEvent?(.limited)
            open()
            return
        }

        // 1007/1008: kalit, model yoki limit xatosi. Qayta urinish foyda bermaydi.
        if (code == 1007 || code == 1008) && resumeHandle == nil {
            onEvent?(.failed(reason.isEmpty ? "Gemini ulanishni rad etdi (\(code))." : Self.explain(reason)))
            return
        }
        if code == 1007 || code == 1008 { resumeHandle = nil }

        attempts += 1
        guard attempts <= 5 else {
            onEvent?(.failed(reason.isEmpty ? "Internet uzildi: \(error.localizedDescription)" : Self.explain(reason)))
            return
        }
        scheduleReconnect(after: Double(min(attempts, 4)))
    }

    static func explain(_ reason: String, now: Date = Date()) -> String {
        if reason.localizedCaseInsensitiveContains("quota") || reason.localizedCaseInsensitiveContains("exhausted") {
            let reset = Usage.nextReset(after: now).formatted(date: .omitted, time: .shortened)
            return "Gemini limiti tugadi. Bir ozdan keyin urinib ko'ring. Kunlik limit bo'lsa, soat \(reset) da yangilanadi."
        }
        return "Gemini: \(reason)"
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
            let waiting = waitingAudio
            waitingAudio = []
            waitingBytes = 0
            waiting.forEach(sendAudio)
            let results = waitingResults
            waitingResults = []
            results.forEach(sendText)
        }
        if let update = json["sessionResumptionUpdate"] as? [String: Any],
           update["resumable"] as? Bool == true,
           let handle = update["newHandle"] as? String {
            resumeHandle = handle
        }
        if let calls = (json["toolCall"] as? [String: Any])?["functionCalls"] as? [[String: Any]] {
            for call in calls {
                guard let id = call["id"] as? String, let name = call["name"] as? String else { continue }
                onEvent?(.toolCall(ToolCall(id: id, name: name, args: call["args"] as? [String: Any] ?? [:])))
            }
        }
        if let ids = (json["toolCallCancellation"] as? [String: Any])?["ids"] as? [String] {
            onEvent?(.toolCancelled(ids))
        }
        if let content = json["serverContent"] as? [String: Any] {
            handleContent(content)
        }
        if let notice = json["goAway"] as? [String: Any] { leave(Self.seconds(notice["timeLeft"])) }
    }

    static func seconds(_ value: Any?) -> Double {
        Double((value as? String ?? "").replacingOccurrences(of: "s", with: "")) ?? 5
    }

    /// Server ulanishni yopmoqchi. Gapni o'rtasidan kesmay, jimlikda yangisini ochamiz.
    private func leave(_ timeLeft: Double) {
        guard farewell == nil, let task = socket else { return }
        let deadline = Date().addingTimeInterval(max(0, timeLeft - 2))
        farewell = Task { [weak self] in
            while Date() < deadline, self?.isBusy?() == true {
                try? await Task.sleep(nanoseconds: 200_000_000)
                if Task.isCancelled { return }
            }
            guard let self, self.socket === task else { return }
            self.farewell = nil
            self.closeSocket()
            self.scheduleReconnect(after: 0.1)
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
