import UIKit

/// Kadrlarni kichraytirib JPEG qiladi, ko'pi bilan sekundiga bitta.
final class FrameEncoder {
    private let lock = NSLock()
    private var last = Date.distantPast

    func encodeIfDue(_ image: UIImage, interval: TimeInterval = 1.0, maxSide: CGFloat = 1_024) -> Data? {
        lock.lock()
        let now = Date()
        let due = now.timeIntervalSince(last) >= interval
        if due { last = now }
        lock.unlock()
        guard due else { return nil }

        let scale = min(1, maxSide / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.7) { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}
