import NaturalLanguage
import UIKit
import Vision

/// Yozuvni telefonning o'zida o'qiydi: internet va Gemini limitini sarflamaydi.
enum LabelReader {
    struct Reading: Equatable {
        var lines: [String]
        var codes: [String]
        var text: String { lines.joined(separator: "\n") }
        var isEmpty: Bool { lines.isEmpty && codes.isEmpty }
        var summary: String {
            var parts: [String] = []
            if !lines.isEmpty { parts.append("Yozuv:\n\(lines.joined(separator: "\n"))") }
            if !codes.isEmpty { parts.append("Shtrix yoki QR kod: \(codes.joined(separator: ", "))") }
            return parts.joined(separator: "\n")
        }
    }

    static func read(_ image: UIImage, codes: Bool = false) async -> Reading {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                guard let cg = image.cgImage else { return done.resume(returning: Reading(lines: [], codes: [])) }
                let words = VNRecognizeTextRequest()
                words.recognitionLevel = .accurate
                // Model va seriya raqamlarini "tuzatib" yubormasin.
                words.usesLanguageCorrection = false
                words.automaticallyDetectsLanguage = true
                words.minimumTextHeight = 0.012
                let bars = VNDetectBarcodesRequest()
                try? VNImageRequestHandler(cgImage: cg, orientation: orientation(image)).perform(codes ? [words, bars] : [words])
                let lines = (words.results ?? []).compactMap { item -> String? in
                    guard let best = item.topCandidates(1).first, best.confidence >= 0.4 else { return nil }
                    return best.string
                }
                done.resume(returning: Reading(
                    lines: Array(lines.prefix(60)),
                    codes: (bars.results ?? []).compactMap(\.payloadStringValue).prefix(5).map { String($0.prefix(200)) }))
            }
        }
    }

    private static func orientation(_ image: UIImage) -> CGImagePropertyOrientation {
        switch image.imageOrientation {
        case .right: return .right
        case .left: return .left
        case .down: return .down
        default: return .up
        }
    }
}

/// Avto-tarjimon qachon gapirishini hal qiladi: yozuv chet tilida, tiniq va yangi bo'lsa.
struct TextWatcher {
    private var candidate: Set<String> = []
    private var spoken: [Set<String>] = []

    /// Tarjima qilinadigan matn, yoki nil.
    mutating func next(_ text: String) -> String? {
        let words = Self.words(text)
        guard words.count >= 2, Self.isForeign(text) else {
            candidate = []
            return nil
        }
        // Ikki marta ketma-ket bir xil ko'rinsa, qo'l va kamera to'xtagan bo'ladi.
        defer { candidate = words }
        guard Self.similarity(words, candidate) >= 0.5,
              !spoken.contains(where: { Self.similarity(words, $0) >= 0.45 }) else { return nil }
        spoken = Array((spoken + [words]).suffix(12))
        return String(text.prefix(1_500))
    }

    static func words(_ text: String) -> Set<String> {
        Set(text.lowercased().split { !$0.isLetter }.filter { $0.count >= 3 }.map(String.init))
    }

    static func similarity(_ a: Set<String>, _ b: Set<String>) -> Double {
        let all = a.union(b).count
        return all == 0 ? 0 : Double(a.intersection(b).count) / Double(all)
    }

    private static let uzbek: Set<String> = [
        "va", "bilan", "uchun", "bu", "yoki", "emas", "kerak", "bo'lgan", "qilish", "hamda", "ham", "bor", "yo'q",
        "ва", "билан", "учун", "ёки", "эмас", "керак", "бўлган", "қилиш", "ҳамда", "ҳам", "бор", "йўқ",
    ]

    /// Tizim o'zbek tilini tanimaydi, shuning uchun uni so'z va harflaridan ajratamiz.
    static func isForeign(_ text: String) -> Bool {
        let plain = text.lowercased()
            .replacingOccurrences(of: "[‘’ʻʼ`´]", with: "'", options: .regularExpression)
        let tokens = plain.split { !($0.isLetter || $0 == "'") }.map(String.init)
        guard !tokens.isEmpty else { return false }
        let marks = tokens.filter { word in
            uzbek.contains(word) || word.contains("o'") || word.contains("g'")
                || word.contains { "ўқғҳ".contains($0) }
        }
        if Double(marks.count) / Double(tokens.count) >= 0.12 { return false }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        return recognizer.dominantLanguage != nil
    }
}
