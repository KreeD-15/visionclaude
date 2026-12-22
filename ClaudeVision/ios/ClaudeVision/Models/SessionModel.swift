import AVFoundation
import Combine
import SwiftUI

enum FrameSource: String, CaseIterable, Identifiable {
    case glasses, phone
    var id: String { rawValue }
    var title: String { self == .glasses ? "Ko'zoynak" : "iPhone" }
}

@MainActor
final class SessionModel: ObservableObject {
    enum Phase { case idle, connecting, live }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var preview: UIImage?
    @Published private(set) var cameraStatus = ""
    @Published private(set) var micName = ""
    @Published private(set) var micReady = false
    @Published private(set) var framesSent = 0
    @Published private(set) var transcript: [TranscriptLine] = []
    @Published var errorMessage: String?
    @Published var isMuted = false { didSet { muteChanged() } }

    @AppStorage("source") var source: FrameSource = .glasses
    @AppStorage("mode") var mode: AssistantMode = .general
    @AppStorage("model") var model: LiveModel = .flash31
    @AppStorage("glassesMic") var useGlassesMic = true
    @Published var apiKey = KeychainStore.load()

    let glasses = GlassesCamera()
    private let phone = PhoneCamera()
    private let client = GeminiLiveClient()
    private let audio = LiveAudio()
    private var lineOpen = false
    private var watch: AnyCancellable?

    init() {
        watch = glasses.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }

        let preview: (UIImage) -> Void = { [weak self] image in
            guard let self, self.phase != .idle else { return }
            self.preview = image
        }
        let jpeg: (Data) -> Void = { [weak self] data in
            guard let self, self.phase == .live else { return }
            self.client.sendFrame(data)
            self.framesSent += 1
        }
        glasses.onPreview = preview
        glasses.onJPEG = jpeg
        glasses.onStatus = { [weak self] in self?.cameraStatus = $0 }
        glasses.onError = { [weak self] in self?.errorMessage = $0 }
        phone.onPreview = preview
        phone.onJPEG = jpeg

        audio.onMicData = { [weak self] data in
            Task { @MainActor in
                guard let self, !self.isMuted else { return }
                self.client.sendAudio(data)
            }
        }
        audio.onProblem = { [weak self] text in
            Task { @MainActor in self?.errorMessage = text }
        }
        audio.onReady = { [weak self] ready in
            Task { @MainActor in
                guard let self, self.phase != .idle else { return }
                self.micReady = ready
                if ready { self.micName = self.audio.inputName }
            }
        }
        client.onEvent = { [weak self] in self?.handle($0) }
    }

    func saveKey(_ value: String) {
        apiKey = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if !KeychainStore.save(apiKey) {
            errorMessage = "Kalit saqlanmadi. Ilova yopilsa, qayta kiritish kerak bo'ladi."
        }
    }

    // MARK: - Boshlash / to'xtatish

    func start() async {
        guard phase == .idle else { return }
        errorMessage = nil
        guard !apiKey.isEmpty else {
            errorMessage = "Avval Sozlamalarda Gemini API kalitini kiriting."
            return
        }
        phase = .connecting
        guard await AVAudioApplication.requestRecordPermission() else {
            stop()
            errorMessage = "Mikrofonga ruxsat berilmagan. iPhone sozlamalaridan yoqing."
            return
        }
        guard phase == .connecting else { return }

        transcript = []
        framesSent = 0
        isMuted = false
        UIApplication.shared.isIdleTimerDisabled = true

        do {
            // Tartib muhim: avval ovoz yo'li (HFP), keyin kamera.
            try await audio.start(useGlassesMic: useGlassesMic)
            micName = audio.inputName
        } catch is CancellationError {
            return
        } catch {
            stop()
            errorMessage = "Ovoz: \(error.localizedDescription)"
            return
        }
        guard phase == .connecting else { return }
        client.connect(.init(apiKey: apiKey, model: model.rawValue, systemPrompt: mode.systemPrompt))
        await startCamera()
    }

    func stop() {
        phase = .idle
        client.disconnect()
        audio.stop()
        glasses.stop()
        phone.stop()
        preview = nil
        cameraStatus = ""
        lineOpen = false
        micReady = false
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func ask(_ text: String) {
        guard phase == .live else { return }
        client.sendText(text)
        append(.user, text)
        lineOpen = false
    }

    private func startCamera() async {
        // Ko'zoynak kamerasi Meta'da ro'yxatdan o'tmagan bo'lsa, suhbat kamerasiz qolmasin.
        let useGlasses = source == .glasses && glasses.isRegistered
        switch useGlasses {
        case true:
            glasses.start()
        case false:
            do {
                try await phone.start()
                if phase == .idle { phone.stop() } else {
                    cameraStatus = source == .glasses
                        ? "Ko'zoynak kamerasi ulanmagan, iPhone ko'ryapti"
                        : "iPhone kamerasi ko'ryapti"
                }
            } catch {
                cameraStatus = "Kamera ochilmadi"
                errorMessage = error.localizedDescription
            }
        }
    }

    private func muteChanged() {
        if isMuted { client.endAudioStream() }
    }

    // MARK: - Gemini hodisalari

    private func handle(_ event: GeminiLiveClient.Event) {
        switch event {
        case .ready:
            phase = .live
            micName = audio.inputName
        case .audio(let data):
            audio.play(data)
        case .userText(let text):
            append(.user, text)
        case .assistantText(let text):
            append(.assistant, text)
        case .interrupted:
            audio.stopPlayback()
            lineOpen = false
        case .turnComplete:
            lineOpen = false
        case .reconnecting:
            if phase == .live { phase = .connecting }
        case .failed(let text):
            stop()
            errorMessage = text
        }
    }

    /// Transkript bo'lak-bo'lak keladi, bir gapni bitta qatorga yig'amiz.
    private func append(_ role: TranscriptLine.Role, _ text: String) {
        if lineOpen, let last = transcript.indices.last, transcript[last].role == role {
            transcript[last].text += text
        } else {
            transcript.append(TranscriptLine(role: role, text: text))
            if transcript.count > 100 { transcript.removeFirst() }
        }
        lineOpen = true
    }
}
