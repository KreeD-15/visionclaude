import MWDATCamera
import MWDATCore
import UIKit

/// Ray-Ban Meta kamerasi (Meta Wearables Device Access Toolkit 1.0.1).
@MainActor
final class GlassesCamera: ObservableObject {
    @Published private(set) var isRegistered = false
    @Published private(set) var hasDevice = false

    var onImage: ((UIImage) -> Void)?
    var onJPEG: ((Data) -> Void)?
    var onFPS: ((Int) -> Void)?
    var onStatus: ((String) -> Void)?
    var onError: ((String) -> Void)?
    /// Kamera umuman ishlamadi: chaqiruvchi iPhone kamerasiga o'tadi.
    var onFailed: ((String) -> Void)?

    private let selector = AutoDeviceSelector(wearables: Wearables.shared)
    private var deviceSession: DeviceSession?
    private var camera: Camera?
    private var meter = FPSMeter()
    private var tokens = ListenerTokenBag()
    private var startTask: Task<Void, Never>?
    private var watchers: [Task<Void, Never>] = []

    init() {
        isRegistered = Wearables.shared.registrationState == .registered
        watchers.append(Task { [weak self] in
            for await state in Wearables.shared.registrationStateStream() {
                guard let self else { return }
                self.isRegistered = state == .registered
            }
        })
        let devices = selector.activeDeviceStream()
        watchers.append(Task { [weak self] in
            for await device in devices {
                self?.hasDevice = device != nil
            }
        })
    }

    func register() async throws {
        guard Wearables.shared.registrationState != .registered else { return }
        try await Wearables.shared.startRegistration()
    }

    func unregister() async throws {
        try await Wearables.shared.startUnregistration()
    }

    func start() {
        stop()
        startTask = Task { [weak self] in
            do {
                try await self?.run()
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self?.stop()
                self?.onFailed?(error.localizedDescription)
            }
        }
    }

    func stop() {
        startTask?.cancel()
        startTask = nil
        tokens.clear()
        tokens = ListenerTokenBag()
        camera?.stop()
        camera = nil
        deviceSession?.stop()
        deviceSession = nil
    }

    private func run() async throws {
        let wearables = Wearables.shared
        guard wearables.registrationState == .registered else {
            throw Self.error("Ko'zoynak hali ulanmagan. Sozlamalardan ulang.")
        }

        onStatus?("Ko'zoynakka ulanmoqda")
        // Ko'zoynak yoqilib, topilishini 15 soniya kutamiz.
        for _ in 0..<30 where selector.activeDevice == nil {
            try await Task.sleep(nanoseconds: 500_000_000)
        }
        guard selector.activeDevice != nil else {
            throw Self.error("Ko'zoynak topilmadi. Taqing, Bluetooth va Meta AI ilovasini tekshiring.")
        }

        let session = try wearables.createSession(deviceSelector: selector)
        deviceSession = session
        session.errorPublisher.listen { [weak self] error in
            let text = error.localizedDescription
            Task { @MainActor in self?.onError?("Ko'zoynak: \(text)") }
        }.store(in: tokens)

        let states = session.stateStream()
        try session.start()
        var started = false
        for await state in states {
            if state == .started {
                started = true
                break
            }
            if state == .stopped { break }
        }
        try Task.checkCancellation()
        guard started else { throw Self.error("Ko'zoynak javob bermadi. Taqib, qayta urinib ko'ring.") }

        if try await wearables.checkPermissionStatus(.camera) != .granted {
            onStatus?("Meta AI'da kameraga ruxsat bering")
            guard try await wearables.requestPermission(.camera) == .granted else {
                throw Self.error("Meta AI'da kameraga ruxsat berilmadi.")
            }
        }
        try Task.checkCancellation()

        // 30 fps so'raymiz. Bluetooth tezligi yetmasa, SDK sifat yoki tezlikni o'zi pasaytiradi.
        let config = StreamConfiguration(videoCodec: .raw, resolution: .medium, frameRate: 30)
        guard let camera = try session.addCamera(config: config) else {
            throw Self.error("Ko'zoynak kamerasi ochilmadi.")
        }
        self.camera = camera

        let encoder = FrameEncoder()
        camera.stream.videoFramePublisher.listen { [weak self] frame in
            guard let image = frame.makeUIImage() else { return }
            let jpeg = encoder.encodeIfDue(image)
            Task { @MainActor in
                guard let self else { return }
                if let fps = self.meter.tick(Date()) { self.onFPS?(fps) }
                self.onImage?(image)
                if let jpeg { self.onJPEG?(jpeg) }
            }
        }.store(in: tokens)
        camera.stream.statePublisher.listen { [weak self] state in
            Task { @MainActor in
                switch state {
                case .streaming: self?.onStatus?("Ko'zoynak ko'ryapti")
                case .waitingForDevice, .starting: self?.onStatus?("Kamera ochilmoqda")
                case .paused: self?.onStatus?("Kamera pauzada. Ko'zoynakni bir marta bosing")
                case .stopped:
                    // Ko'zoynak yechildi yoki uzildi, suhbat kamerasiz qolmasin.
                    guard let self, self.camera != nil else { return }
                    self.stop()
                    self.onFailed?("Ko'zoynak kamerasi to'xtadi.")
                default: break
                }
            }
        }.store(in: tokens)
        camera.stream.errorPublisher.listen { [weak self] error in
            let text = error.localizedDescription
            Task { @MainActor in self?.onError?("Kamera: \(text)") }
        }.store(in: tokens)
        camera.stream.start()
    }

    private static func error(_ text: String) -> NSError {
        NSError(domain: "GlassesCamera", code: 1, userInfo: [NSLocalizedDescriptionKey: text])
    }
}
