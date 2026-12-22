import Foundation

/// Gemini Live modeli. Google 3.8 da ovozga javob bermay qolish xatosi haqida
/// shikoyatlar bor (2026-yil noyabr), shuning uchun standart tanlov 3.1.
enum LiveModel: String, CaseIterable, Identifiable {
    case flash31 = "gemini-3.1-flash-live-preview"
    case live38 = "gemini-3.8-live"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .flash31: return "Gemini 3.1 Flash Live"
        case .live38: return "Gemini 3.8 Live"
        }
    }
}

enum AssistantMode: String, CaseIterable, Identifiable {
    case general, mechanic, electrician, reader

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "Umumiy"
        case .mechanic: return "Avtousta"
        case .electrician: return "Elektrik"
        case .reader: return "O'qish"
        }
    }

    var icon: String {
        switch self {
        case .general: return "eye.fill"
        case .mechanic: return "wrench.and.screwdriver.fill"
        case .electrician: return "bolt.fill"
        case .reader: return "doc.text.viewfinder"
        }
    }

    private var role: String {
        switch self {
        case .general:
            return "Help with whatever the user is looking at: objects, text, places, tasks."
        case .mechanic:
            return "Act as an experienced car mechanic. Identify parts, look for leaks, worn belts, loose hoses and connectors, corrosion and burnt wires. Diagnose step by step: suggest ONE check at a time, starting with the simplest and cheapest, then ask what the user sees or hears."
        case .electrician:
            return "Act as an experienced electrician. Identify breakers, wires, sockets and meters. Always make sure the power is off and verified with a tester before suggesting that anything is touched."
        case .reader:
            return "Read visible text exactly as written. If it is not in Uzbek, also give a short Uzbek translation."
        }
    }

    var systemPrompt: String {
        """
        You are a hands-free assistant. The user wears camera glasses; you receive about one video frame per second from their point of view, plus their voice.
        Always speak Uzbek (o'zbek tili), naturally and simply. Switch language only if the user speaks another language. Common Russian names for parts are fine because the user knows them.
        Keep answers to one to three short sentences unless asked for more.
        \(role)
        Only describe what is really visible. If the picture is blurry, dark or the part is out of view, say so and ask the user to move closer or change the angle. Never invent part names, numbers, readings or fault codes; say when you are unsure.
        Before suggesting work near hot, moving, pressurised, fuel or high-voltage parts, give a short safety warning first.
        """
    }
}

struct TranscriptLine: Identifiable, Equatable {
    enum Role { case user, assistant }
    let id = UUID()
    let role: Role
    var text: String
}
