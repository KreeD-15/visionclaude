import UIKit

/// Kadrlarni kichraytirib JPEG qiladi, ko'pi bilan sekundiga bitta.
final class FrameEncoder {
    private let lock = NSLock()
    private var last = Date.distantPast

    func encodeIfDue(_ image: UIImage, interval: TimeInterval = 1.0) -> Data? {
        lock.lock()
        let now = Date()
        let due = now.timeIntervalSince(last) >= interval
        if due { last = now }
        lock.unlock()
        return due ? Self.jpeg(image, maxSide: 1_024, quality: 0.7) : nil
    }

    static func jpeg(_ image: UIImage, maxSide: CGFloat, quality: CGFloat) -> Data {
        let scale = min(1, maxSide / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: quality) { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

/// Jonli sharh uchun: manzara o'zgarmagan bo'lsa, gapirib charchatmaymiz.
struct SceneChange {
    private var last: [UInt8]?

    mutating func isNew(_ image: UIImage, threshold: Int = 14) -> Bool {
        guard let now = Self.thumbnail(image) else { return false }
        defer { if last == nil { last = now } }
        guard let last else { return true }
        let difference = zip(now, last).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) } / now.count
        guard difference >= threshold else { return false }
        self.last = now
        return true
    }

    private static func thumbnail(_ image: UIImage) -> [UInt8]? {
        guard let cg = image.cgImage else { return nil }
        let side = 16
        var pixels = [UInt8](repeating: 0, count: side * side)
        let drawn = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(
                data: raw.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return drawn ? pixels : nil
    }
}

/// Haqiqiy kadr tezligi, sekundiga bir marta yangilanadi.
struct FPSMeter {
    private var count = 0
    private var since: Date?

    mutating func tick(_ now: Date) -> Int? {
        guard let start = since else {
            since = now
            return nil
        }
        count += 1
        let elapsed = now.timeIntervalSince(start)
        guard elapsed >= 1 else { return nil }
        let fps = Int((Double(count) / elapsed).rounded())
        count = 0
        since = now
        return fps
    }
}
