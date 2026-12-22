import AVFoundation

/// Mikrofon (16 kHz PCM) va Gemini ovozi (24 kHz PCM).
final class LiveAudio {
    /// Audio oqimida chaqiriladi.
    var onMicData: ((Data) -> Void)?
    /// Quyidagilar asosiy oqimda chaqiriladi.
    var onProblem: ((String) -> Void)?
    var onReady: ((Bool) -> Void)?

    private var engine = AVAudioEngine()
    private var player = AVAudioPlayerNode()
    private var useGlassesMic = true
    private var generation = 0
    private var monitor: Task<Void, Never>?
    private var interruption: NSObjectProtocol?
    private var health = AudioHealth()
    private var lastAction = Date()
    private var tapFormat: AVAudioFormat?
    private var hasTap = false
    private var reportedReady = false
    private var playbackEnds = Date.distantPast

    private let lock = NSLock()
    private var lastBuffer: Date?
    /// Aks-sado filtri yo'q bo'lsa, ilova o'z ovozini eshitmasligi uchun gapirganda mikrofon yopiladi.
    private var halfDuplex = false
    private var speakingUntil = Date.distantPast

    private let playFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: 24_000, channels: 1, interleaved: false)!
    private let micFormat = AVAudioFormat(
        commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!

    var isSpeaking: Bool { playbackEnds > Date() }

    var inputName: String {
        AVAudioSession.sharedInstance().currentRoute.inputs.first?.portName ?? "Mikrofon yo'q"
    }

    var isGlassesMicActive: Bool {
        AVAudioSession.sharedInstance().currentRoute.inputs.contains { $0.portType == .bluetoothHFP }
    }

    /// Ko'zoynak ovozi: HFP yo'li kamera oqimidan OLDIN ochilishi kerak.
    @MainActor
    func start(useGlassesMic: Bool) async throws {
        stop()
        self.useGlassesMic = useGlassesMic
        let current = generation
        health = AudioHealth()
        reportedReady = false
        try configureSession()
        await waitForGlasses()
        guard current == generation else { throw CancellationError() }
        rebuild(filter: true)
        observeInterruptions()
        monitor = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard let self, !Task.isCancelled, current == self.generation else { return }
                self.checkHealth()
            }
        }
    }

    @MainActor
    func stop() {
        generation += 1
        monitor?.cancel()
        monitor = nil
        if let interruption { NotificationCenter.default.removeObserver(interruption) }
        interruption = nil
        stopEngine()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    @MainActor
    func play(_ pcm24k: Data) {
        guard engine.isRunning else { return }
        let frames = pcm24k.count / 2
        guard frames > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: playFormat, frameCapacity: AVAudioFrameCount(frames)),
              let out = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = AVAudioFrameCount(frames)
        pcm24k.withUnsafeBytes { raw in
            for i in 0..<frames {
                let sample = Int16(littleEndian: raw.loadUnaligned(fromByteOffset: i * 2, as: Int16.self))
                out[i] = Float(sample) / 32_768
            }
        }
        player.scheduleBuffer(buffer, completionHandler: nil)
        if !player.isPlaying { player.play() }
        setPlaybackEnds(max(playbackEnds, Date()).addingTimeInterval(Double(frames) / 24_000))
    }

    @MainActor
    func stopPlayback() {
        player.stop()
        setPlaybackEnds(.distantPast)
    }

    // MARK: - Sog'liq nazorati

    @MainActor
    private func checkHealth() {
        lock.lock()
        let buffer = lastBuffer
        lock.unlock()
        let action = health.check(
            now: Date(), engineRunning: engine.isRunning, lastAction: lastAction,
            lastBuffer: buffer, glassesMic: useGlassesMic)
        switch action {
        case .healthy: report(true)
        case .wait: break
        case .resume:
            report(false)
            resume()
        case .rebuild:
            report(false)
            rebuild(filter: true)
        case .rebuildWithoutFilter:
            report(false)
            rebuild(filter: false)
            if health.failures == 8 {
                onProblem?("Mikrofon ochilmayapti. Boshqa ilovada qo'ng'iroq ochiq bo'lsa, uni yoping.")
            }
        case .phoneMic:
            report(false)
            useGlassesMic = false
            try? configureSession()
            rebuild(filter: true)
            onProblem?("Ko'zoynak mikrofoni javob bermadi, iPhone mikrofoniga o'tdim.")
        }
    }

    @MainActor
    private func report(_ ready: Bool) {
        guard ready != reportedReady else { return }
        reportedReady = ready
        onReady?(ready)
    }

    /// Yo'l almashganda dvigatel to'xtaydi. Format o'zgarmagan bo'lsa, shuni davom ettirish yetadi.
    @MainActor
    private func resume() {
        let format = engine.inputNode.outputFormat(forBus: 0)
        guard hasTap, let tapFormat, format == tapFormat else { return rebuild(filter: true) }
        lastAction = Date()
        engine.prepare()
        do { try engine.start() } catch { rebuild(filter: true) }
    }

    @MainActor
    private func rebuild(filter: Bool) {
        stopEngine()
        do {
            try startEngine(filter: filter && !isGlassesMicActive)
        } catch {
            print("[Audio] \(error)")
            stopEngine()
        }
        lastAction = Date()
    }

    // MARK: - Ichki

    private func configureSession() throws {
        let session = AVAudioSession.sharedInstance()
        var options: AVAudioSession.CategoryOptions = [.defaultToSpeaker]
        if useGlassesMic { options.insert(.allowBluetoothHFP) }
        try session.setCategory(.playAndRecord, mode: .voiceChat, options: options)
        try session.setActive(true)
        let glasses = session.availableInputs?.first { $0.portType == .bluetoothHFP }
        try session.setPreferredInput(useGlassesMic ? glasses : nil)
    }

    /// Ko'zoynak mikrofoniga o'tish bir necha soniya oladi.
    @MainActor
    private func waitForGlasses() async {
        let inputs = AVAudioSession.sharedInstance().availableInputs ?? []
        guard useGlassesMic, inputs.contains(where: { $0.portType == .bluetoothHFP }) else { return }
        for _ in 0..<12 where !isGlassesMicActive {
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
    }

    private func startEngine(filter: Bool) throws {
        engine = AVAudioEngine()
        player = AVAudioPlayerNode()
        let input = engine.inputNode
        if filter { try input.setVoiceProcessingEnabled(true) }

        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: playFormat)

        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0,
              let converter = AVAudioConverter(from: format, to: micFormat) else {
            throw NSError(domain: "LiveAudio", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Mikrofon formati hali tayyor emas."])
        }
        // Ovoz filtri bir necha kanal berishi mumkin, birinchisi yetadi.
        converter.channelMap = [0]

        lock.lock()
        halfDuplex = !filter && !isGlassesMicActive
        lock.unlock()

        let target = micFormat
        input.installTap(onBus: 0, bufferSize: 2_048, format: format) { [weak self] buffer, _ in
            guard let self else { return }
            let now = Date()
            self.lock.lock()
            self.lastBuffer = now
            let blocked = self.halfDuplex && self.speakingUntil.addingTimeInterval(0.3) > now
            self.lock.unlock()
            guard !blocked, let data = Self.convert(buffer, with: converter, to: target) else { return }
            self.onMicData?(data)
        }
        hasTap = true
        tapFormat = format
        engine.prepare()
        try engine.start()
    }

    private func stopEngine() {
        if hasTap { engine.inputNode.removeTap(onBus: 0) }
        hasTap = false
        tapFormat = nil
        if engine.isRunning {
            player.stop()
            engine.stop()
        }
        setPlaybackEnds(.distantPast)
    }

    private func setPlaybackEnds(_ date: Date) {
        playbackEnds = date
        lock.lock()
        speakingUntil = date
        lock.unlock()
    }

    private static func convert(
        _ buffer: AVAudioPCMBuffer, with converter: AVAudioConverter, to format: AVAudioFormat
    ) -> Data? {
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var consumed = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if consumed {
                status.pointee = .noDataNow
                return nil
            }
            consumed = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, output.frameLength > 0, let samples = output.int16ChannelData?[0] else { return nil }
        return Data(bytes: samples, count: Int(output.frameLength) * 2)
    }

    /// Telefon qo'ng'irog'i tugagach, ovoz sessiyasini qayta yoqamiz.
    @MainActor
    private func observeInterruptions() {
        interruption = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .ended else { return }
            Task { @MainActor in
                guard let self, self.monitor != nil else { return }
                try? self.configureSession()
                self.rebuild(filter: true)
            }
        }
    }
}
