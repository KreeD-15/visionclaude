import Foundation

/// Ilova gapirayotganda ko'zoynak mikrofoni uning o'z ovozini ham eshitadi. Shu ovoz Gemini'ga
/// borsa, u "odam gapirdi" deb o'z javobini kesib qo'yadi. Faqat aniq, baland gap o'tadi.
struct EchoGate {
    /// nil bo'lsa, ilova gapirayotganda mikrofon butunlay yopiq.
    var threshold: Double?
    private var held: [Data] = []
    private var loud = 0
    private var openUntil = Date.distantPast

    init(threshold: Double?) { self.threshold = threshold }

    mutating func pass(_ data: Data, level: Double, speaking: Bool, now: Date) -> [Data] {
        guard speaking else {
            held = []
            loud = 0
            return [data]
        }
        guard let threshold else { return [Data(count: data.count)] }
        if openUntil > now {
            if level >= threshold * 0.6 { openUntil = now.addingTimeInterval(1.2) }
            return [data]
        }
        held = Array((held + [data]).suffix(4))
        loud = level >= threshold ? loud + 1 : 0
        guard loud >= 3 else { return [Data(count: data.count)] }
        // Gapning boshi yo'qolmasin: ushlab turilgan bo'laklarni ham yuboramiz.
        openUntil = now.addingTimeInterval(1.2)
        defer { held = []; loud = 0 }
        return held
    }
}

/// Atrofdagi doimiy shovqinni odam gapidan ajratadi.
struct VoiceMeter {
    private var noise = 0.05

    mutating func isSpeech(_ level: Double) -> Bool {
        noise += (level - noise) * (level < noise ? 0.2 : 0.01)
        return level > max(0.15, noise * 2)
    }
}

/// Suhbat matni. Gemini odam gapining matnini ba'zan o'z javobidan keyin yuboradi,
/// shuning uchun qatorlar kelish vaqti emas, navbat bo'yicha yig'iladi.
struct Transcript: Equatable {
    private(set) var lines: [TranscriptLine] = []
    private var user: UUID?
    private var reply: UUID?

    mutating func hear(_ text: String) {
        if extend(user, text) { return }
        let line = TranscriptLine(role: .user, text: text)
        user = line.id
        if let reply, let index = lines.firstIndex(where: { $0.id == reply }) {
            lines.insert(line, at: index)
        } else {
            add(line)
        }
    }

    mutating func say(_ text: String) {
        if extend(reply, text) { return }
        let line = TranscriptLine(role: .assistant, text: text)
        reply = line.id
        add(line)
    }

    /// Bir marta to'liq keladigan qator: yozilgan savol, Claude javobi, bajarilgan ish.
    mutating func put(_ role: TranscriptLine.Role, _ text: String) {
        add(TranscriptLine(role: role, text: text))
        reply = nil
    }

    mutating func endTurn() {
        user = nil
        reply = nil
    }

    private mutating func extend(_ id: UUID?, _ text: String) -> Bool {
        guard let id, let index = lines.firstIndex(where: { $0.id == id }) else { return false }
        lines[index].text += text
        return true
    }

    private mutating func add(_ line: TranscriptLine) {
        lines.append(line)
        if lines.count > 200 { lines.removeFirst() }
    }
}
