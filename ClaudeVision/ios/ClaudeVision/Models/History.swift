import Foundation

struct Conversation: Identifiable, Codable, Equatable {
    var id = UUID()
    var date: Date
    var lines: [TranscriptLine]

    var title: String { lines.first { $0.role == .user }?.text ?? lines.first?.text ?? "Suhbat" }
    var shareText: String {
        lines.map { "\($0.speaker): \($0.text.trimmingCharacters(in: .whitespacesAndNewlines))" }
            .joined(separator: "\n\n")
    }
}

/// Suhbatlar matni faqat telefonda saqlanadi, rasm va ovoz saqlanmaydi.
@MainActor
final class History: ObservableObject {
    @Published private(set) var items: [Conversation] = []
    private let file: URL

    init(file: URL = URL.applicationSupportDirectory.appending(path: "suhbatlar.json")) {
        self.file = file
        if let data = try? Data(contentsOf: file) {
            items = (try? JSONDecoder().decode([Conversation].self, from: data)) ?? []
        }
    }

    func add(_ lines: [TranscriptLine], date: Date = Date()) {
        guard !lines.isEmpty else { return }
        items.insert(Conversation(date: date, lines: lines), at: 0)
        items = Array(items.prefix(100))
        save()
    }

    func remove(at offsets: IndexSet) {
        items.remove(atOffsets: offsets)
        save()
    }

    private func save() {
        try? FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(items).write(to: file, options: [.atomic, .completeFileProtection])
    }
}
