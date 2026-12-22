import Foundation

/// Gemini Live modeli. 3.8 da ovozga javob bermay qolish haqida shikoyatlar bo'lgan,
/// shuning uchun standart tanlov 3.1.
enum LiveModel: String, CaseIterable, Identifiable {
    case flash31 = "gemini-3.1-flash-live-preview"
    case live38 = "gemini-3.8-live"

    var id: String { rawValue }
    var title: String { self == .flash31 ? "3.1 Flash Live" : "3.8 Live" }
}

enum Brain: String, CaseIterable, Identifiable {
    case gemini, claude
    var id: String { rawValue }
    var title: String { self == .gemini ? "Gemini" : "Claude" }
}

enum Voice: String, CaseIterable, Identifiable {
    case charon = "Charon", puck = "Puck", kore = "Kore", aoede = "Aoede"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .charon: return "Charon, erkak"
        case .puck: return "Puck, erkak"
        case .kore: return "Kore, ayol"
        case .aoede: return "Aoede, ayol"
        }
    }
}

enum QuickAsk: String, CaseIterable, Identifiable {
    case see, read, translate, fault, how

    var id: String { rawValue }
    var title: String {
        switch self {
        case .see: return "Nima ko'ryapsan?"
        case .read: return "Yozuvni o'qi"
        case .translate: return "Tarjima qil"
        case .fault: return "Nosozlikni top"
        case .how: return "Qanday ishlatiladi?"
        }
    }
    var prompt: String {
        switch self {
        case .see: return "Hozir kamerada nima ko'rinyapti? Qisqa aytib ber."
        case .read: return "Kameradagi yozuvni aynan o'qib ber."
        case .translate: return "Kameradagi yozuvni o'zbekchaga tarjima qilib ber."
        case .fault: return "Kameradagi narsada nosozlik yoki shikast ko'rinyaptimi? Birinchi nimani tekshiray?"
        case .how: return "Kameradagi narsa nima va uni qanday ishlataman?"
        }
    }
}

enum Prompts {
    static func system(claude: Bool) -> String {
        let base = """
        You are a hands-free assistant that sees and hears. You receive about one video frame per second from the user's glasses or phone camera, plus their voice.
        Always speak Uzbek (o'zbek tili), naturally and simply. Switch language only if the user speaks another language. Common Russian names for things and parts are fine.
        Help with anything the user looks at: objects, repairs, electronics, computers, documents, signs, food, places. Work out the topic from the picture and the question yourself.
        Keep answers to one to three short sentences unless asked for more.
        Only describe what is really visible. If the picture is blurry, dark or the subject is out of view, say so and tell the user how to move. Never invent names, numbers, readings or codes; say when you are unsure.
        When diagnosing a fault, suggest one check at a time, simplest first.
        Before suggesting work near heat, moving parts, pressure, fuel or mains voltage, give a short safety warning first.
        Messages starting with [SHARH] come from the app, not the user: describe the scene in one short sentence and do not mention the message.
        """
        guard claude else { return base }
        return base + """

        For every real question or request from the user, call \(GeminiLiveClient.claudeTool) with their full question, then say its answer aloud faithfully, without adding or changing facts. \
        Answer directly, without the tool, only for greetings, thanks, short confirmations and [SHARH] messages. If the tool reports an error, tell the user what it says.
        """
    }

    static let commentary = "[SHARH] Hozir kamerada nima ko'rinayotganini bitta qisqa gap bilan ayt."
}

struct TranscriptLine: Identifiable, Equatable, Codable {
    enum Role: String, Codable { case user, assistant, claude }
    var id = UUID()
    var role: Role
    var text: String

    var speaker: String {
        switch role {
        case .user: return "Siz"
        case .assistant: return "Gemini"
        case .claude: return "Claude"
        }
    }
}
