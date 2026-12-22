#if DEBUG
import UIKit

/// Simulyatorda kamera yo'q, ekran rasmi uchun oddiy manzara.
enum DemoPhoto {
    static func make() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 720, height: 1_280)).image { context in
            UIColor(red: 0.45, green: 0.47, blue: 0.46, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 720, height: 1_280))
            UIColor(white: 0.82, alpha: 1).setFill()
            UIBezierPath(roundedRect: CGRect(x: 110, y: 260, width: 500, height: 420), cornerRadius: 24).fill()
            for (i, color) in [UIColor.systemRed, .systemBlue, .systemGreen].enumerated() {
                let path = UIBezierPath()
                path.move(to: CGPoint(x: 220 + i * 130, y: 460))
                path.addCurve(
                    to: CGPoint(x: 160 + i * 190, y: 1_280),
                    controlPoint1: CGPoint(x: 210 + i * 130, y: 760), controlPoint2: CGPoint(x: 300 + i * 90, y: 900))
                color.setStroke()
                path.lineWidth = 26
                path.stroke()
            }
        }
    }
}
#endif
