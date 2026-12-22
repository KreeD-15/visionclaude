import AVFoundation
import UIKit

/// iPhone kamerasi: ko'zoynak kamerasi yopiq bo'lganda ham ko'rib turadi.
final class PhoneCamera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    /// Asosiy oqimda chaqiriladi.
    var onImage: ((UIImage) -> Void)?
    var onJPEG: ((Data) -> Void)?
    var onFPS: ((Int) -> Void)?

    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "kozoynak.camera")
    private let context = CIContext()
    private let encoder = FrameEncoder()
    private var meter = FPSMeter()
    private var configured = false
    private var device: AVCaptureDevice?
    private var lastPreview = Date.distantPast

    var hasTorch: Bool { device?.hasTorch ?? false }

    func setTorch(_ on: Bool) {
        queue.async {
            guard let device = self.device, device.hasTorch, (try? device.lockForConfiguration()) != nil else { return }
            device.torchMode = on ? .on : .off
            device.unlockForConfiguration()
        }
    }

    func setZoom(_ factor: CGFloat) {
        queue.async {
            guard let device = self.device, (try? device.lockForConfiguration()) != nil else { return }
            device.ramp(toVideoZoomFactor: min(factor, device.activeFormat.videoMaxZoomFactor), withRate: 8)
            device.unlockForConfiguration()
        }
    }

    func start() async throws {
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            throw Self.error("Kameraga ruxsat berilmagan. Sozlamalardan yoqing.")
        }
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    try self.configure()
                    if !self.session.isRunning { self.session.startRunning() }
                    self.lockFrameRate()
                    done.resume()
                } catch {
                    done.resume(throwing: error)
                }
            }
        }
    }

    func stop() {
        queue.async { if self.session.isRunning { self.session.stopRunning() } }
    }

    /// Qat'iy 30 fps: qorong'ida ham tizim tezlikni pasaytirmaydi.
    /// Sozlama tugagach qo'yiladi, aks holda sessionPreset uni bekor qiladi.
    private func lockFrameRate() {
        guard let device, (try? device.lockForConfiguration()) != nil else { return }
        let frame = CMTime(value: 1, timescale: 30)
        device.activeVideoMinFrameDuration = frame
        device.activeVideoMaxFrameDuration = frame
        device.unlockForConfiguration()
    }

    private func configure() throws {
        guard !configured else { return }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .hd1920x1080
        // Ovozni LiveAudio boshqaradi.
        session.automaticallyConfiguresApplicationAudioSession = false

        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
            throw Self.error("Kamera topilmadi.")
        }
        let input = try AVCaptureDeviceInput(device: device)
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddInput(input), session.canAddOutput(output) else {
            throw Self.error("Kamera ochilmadi.")
        }
        session.addInput(input)
        self.device = device
        session.addOutput(output)
        if let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
        configured = true
    }

    func captureOutput(
        _ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection
    ) {
        let now = Date()
        if let fps = meter.tick(now) { DispatchQueue.main.async { self.onFPS?(fps) } }
        guard now.timeIntervalSince(lastPreview) >= 0.5,
              let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastPreview = now
        let frame = CIImage(cvPixelBuffer: pixels)
        guard let cg = context.createCGImage(frame, from: frame.extent) else { return }
        let image = UIImage(cgImage: cg)
        let jpeg = encoder.encodeIfDue(image)
        DispatchQueue.main.async {
            self.onImage?(image)
            if let jpeg { self.onJPEG?(jpeg) }
        }
    }

    private static func error(_ text: String) -> NSError {
        NSError(domain: "PhoneCamera", code: 1, userInfo: [NSLocalizedDescriptionKey: text])
    }
}
