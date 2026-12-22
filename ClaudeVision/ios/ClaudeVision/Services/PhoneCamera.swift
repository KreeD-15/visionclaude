import AVFoundation
import UIKit

/// Ko'zoynaksiz sinash uchun iPhone kamerasi.
final class PhoneCamera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    /// Asosiy oqimda chaqiriladi.
    var onPreview: ((UIImage) -> Void)?
    var onJPEG: ((Data) -> Void)?

    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "kozoynak.camera")
    private let context = CIContext()
    private let encoder = FrameEncoder()
    private var configured = false
    private var lastPreview = Date.distantPast

    func start() async throws {
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            throw Self.error("Kameraga ruxsat berilmagan. Sozlamalardan yoqing.")
        }
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    try self.configure()
                    if !self.session.isRunning { self.session.startRunning() }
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

    private func configure() throws {
        guard !configured else { return }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .hd1280x720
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
        guard now.timeIntervalSince(lastPreview) >= 0.1,
              let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastPreview = now
        let frame = CIImage(cvPixelBuffer: pixels)
        guard let cg = context.createCGImage(frame, from: frame.extent) else { return }
        let image = UIImage(cgImage: cg)
        let jpeg = encoder.encodeIfDue(image)
        DispatchQueue.main.async {
            self.onPreview?(image)
            if let jpeg { self.onJPEG?(jpeg) }
        }
    }

    private static func error(_ text: String) -> NSError {
        NSError(domain: "PhoneCamera", code: 1, userInfo: [NSLocalizedDescriptionKey: text])
    }
}
