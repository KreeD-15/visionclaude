import Foundation

/// Bugun necha daqiqa gaplashildi: bepul limit qachon tugashini bilish uchun.
@MainActor
final class Usage: ObservableObject {
    @Published private(set) var seconds: Int
    private let defaults: UserDefaults
    private let now: () -> Date

    /// Google kunlik limitni Tinch okeani vaqti bilan yarim tunda yangilaydi.
    static let zone = TimeZone(identifier: "America/Los_Angeles") ?? .current

    init(defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.now = now
        seconds = defaults.string(forKey: "usageDay") == Self.day(now()) ? defaults.integer(forKey: "usageSeconds") : 0
    }

    func addSecond() {
        let day = Self.day(now())
        if defaults.string(forKey: "usageDay") != day {
            seconds = 0
            defaults.set(day, forKey: "usageDay")
        }
        seconds += 1
        defaults.set(seconds, forKey: "usageSeconds")
    }

    static func day(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return "\(parts.year ?? 0)-\(parts.month ?? 0)-\(parts.day ?? 0)"
    }

    /// Limit yangilanadigan vaqt, foydalanuvchining soati bilan.
    static func nextReset(after date: Date = Date()) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.nextDate(after: date, matching: DateComponents(hour: 0), matchingPolicy: .nextTime) ?? date
    }
}
