import AVFoundation

/// Mikrofon (16 kHz PCM) va Gemini ovozi (24 kHz PCM). Ovozli qo'ng'iroq rejimi
/// aks-sadoni o'chiradi, shuning uchun gapirib turganda ham bo'lish mumkin.
final class LiveAudio {
    /// Audio oqimida chaqiriladi.
    var onMicData: ((Data) -> Void)?
    /// Asosiy oqimda chaqiriladi.
    var onProblem: ((String) -> Void)?

    private var engine = AVAudioEngine()
    private var player = AVAudioPlayerNode()
    private var observers: [NSObjectProtocol] = []
    private var useGlassesMic = true
    private(set) var isRunning = false

    private let playFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: 24_000, channels: 1, interleaved: false)!
    private let micFormat = AVAudioFormat(
        commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!

    /// Ko'zoynak ovozi: HFP yo'li kamera oqimidan OLDIN ochilishi kerak.
    func start(useGlassesMic: Bool) throws {
        self.useGlassesMic = useGlassesMic
        try configureSession()
        try startEngine()
        isRunning = true
        observe()
    }

    func stop() {
        isRunning = false
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        stopEngine()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Ayni paytda ishlayotgan mikrofon nomi.
    var inputName: String {
        AVAudioSession.sharedInstance().currentRoute.inputs.first?.portName ?? "mikrofon yo'q"
    }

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
    }

    func stopPlayback() {
        player.stop()
    }

    // MARK: - Ichki

    private func configureSession() throws {
        let session = AVAudioSession.sharedInstance()
        var options: AVAudioSession.CategoryOptions = [.defaultToSpeaker]
        if useGlassesMic { options.insert(.allowBluetoothHFP) }
        try session.setCategory(.playAndRecord, mode: .voiceChat, options: options)
        try session.setActive(true)
        if useGlassesMic,
           let glasses = session.availableInputs?.first(where: { $0.portType == .bluetoothHFP }) {
            try session.setPreferredInput(glasses)
        } else {
            try session.setPreferredInput(nil)
        }
    }

    private func startEngine() throws {
        engine = AVAudioEngine()
        player = AVAudioPlayerNode()
        let input = engine.inputNode
        do {
            try input.setVoiceProcessingEnabled(true)
        } catch {
            print("[Audio] Aks-sado filtri yoqilmadi: \(error)")
        }

        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: playFormat)

        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0,
              let converter = AVAudioConverter(from: format, to: micFormat) else {
            throw NSError(domain: "LiveAudio", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Mikrofon tayyor emas. Qayta urinib ko'ring."])
        }
        // Ovoz filtri bir necha kanal berishi mumkin, birinchisi yetadi.
        converter.channelMap = [0]

        let target = micFormat
        input.installTap(onBus: 0, bufferSize: 2_048, format: format) { [weak self] buffer, _ in
            guard let data = Self.convert(buffer, with: converter, to: target) else { return }
            self?.onMicData?(data)
        }
        engine.prepare()
        try engine.start()
    }

    private func stopEngine() {
        engine.inputNode.removeTap(onBus: 0)
        player.stop()
        engine.stop()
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

    private func observe() {
        let center = NotificationCenter.default
        // Ko'zoynak ulanganda/uzilganda dvigatel to'xtaydi, yangi yo'l bilan qayta ochamiz.
        observers.append(center.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main
        ) { [weak self] note in
            guard let self, self.isRunning, (note.object as? AVAudioEngine) === self.engine else { return }
            self.restart()
        })
        observers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let self, self.isRunning,
                  let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .ended else { return }
            self.restart()
        })
    }

    private func restart() {
        stopEngine()
        do {
            try configureSession()
            try startEngine()
        } catch {
            onProblem?("Ovoz: \(error.localizedDescription)")
        }
    }
}
