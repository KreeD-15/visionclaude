import Contacts
import CoreLocation
import EventKit
import UIKit
import UserNotifications

struct ToolCall {
    var id: String
    var name: String
    var args: [String: Any]

    func text(_ key: String) -> String {
        (args[key] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    func number(_ key: String) -> Double? { (args[key] as? NSNumber)?.doubleValue ?? Double(text(key)) }
}

/// Foydalanuvchi "eslab qol" degan gaplar. Faqat telefonda turadi, sozlamalardan o'chiriladi.
@MainActor
final class Memory: ObservableObject {
    @Published private(set) var notes: [String]
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        notes = defaults.stringArray(forKey: "xotira") ?? []
    }

    func add(_ note: String) {
        guard !note.isEmpty, !notes.contains(note) else { return }
        notes = Array((notes + [note]).suffix(50))
        defaults.set(notes, forKey: "xotira")
    }

    func forget(_ text: String) -> Int {
        let before = notes.count
        notes.removeAll { $0.localizedCaseInsensitiveContains(text) }
        defaults.set(notes, forKey: "xotira")
        return before - notes.count
    }

    func remove(at offsets: IndexSet) {
        notes.remove(atOffsets: offsets)
        defaults.set(notes, forKey: "xotira")
    }
}

/// Telefonda bajariladigan ishlar. Qo'ng'iroq va xabarni oxirida odamning o'zi tasdiqlaydi.
@MainActor
final class AgentTools: NSObject, CLLocationManagerDelegate {
    struct Outcome {
        /// Modelga qaytadigan javob.
        var result: String
        /// Ekranda ko'rinadigan qisqa yozuv, ish bajarilgan bo'lsa.
        var receipt: String?
    }

    let memory: Memory
    /// Kamera chirog'i va kattalashtirishni sessiya boshqaradi.
    var onCamera: ((_ torch: Bool?, _ zoom: Bool?) -> String)?

    var onMode: ((_ translator: Bool?, _ commentary: Bool?) -> String)?
    /// Hozirgi kadrdagi yozuv.
    var onRead: (() async -> LabelReader.Reading?)?

    private let store = EKEventStore()
    private lazy var locator = CLLocationManager()
    private var locationWaiter: CheckedContinuation<CLLocation?, Never>?

    init(memory: Memory) {
        self.memory = memory
        super.init()
    }

    // MARK: - Ta'riflar

    static let declarations: [[String: Any]] = [
        tool("set_timer", "Starts a countdown that rings with a notification.", [
            "minutes": ("NUMBER", "Length in minutes, may be fractional."),
            "title": ("STRING", "What the timer is for."),
        ], required: ["minutes"]),
        tool("set_reminder", "Adds a reminder to the phone's Reminders app.", [
            "title": ("STRING", "What to remind about, in the user's language."),
            "time": ("STRING", "Local date and time as yyyy-MM-ddTHH:mm. Omit if the user gave none."),
        ], required: ["title"]),
        tool("create_event", "Adds an event to the phone's calendar.", [
            "title": ("STRING", "Event title."),
            "time": ("STRING", "Local start as yyyy-MM-ddTHH:mm."),
            "minutes": ("NUMBER", "Duration in minutes, 60 if unknown."),
            "place": ("STRING", "Place, if given."),
        ], required: ["title", "time"]),
        tool("read_calendar", "Lists the user's calendar events for one day.", [
            "day": ("STRING", "Local date as yyyy-MM-dd."),
        ], required: ["day"]),
        tool("open_map", "Opens the maps app with a route to a place.", [
            "place": ("STRING", "Destination name or address."),
        ], required: ["place"]),
        tool("call", "Opens the phone's call confirmation. The user confirms on screen.", [
            "who": ("STRING", "Contact name or phone number."),
        ], required: ["who"]),
        tool("write_message", "Opens a text message draft. The user sends it themselves.", [
            "who": ("STRING", "Contact name or phone number."),
            "text": ("STRING", "Message text."),
        ], required: ["who", "text"]),
        tool("get_location", "Returns the user's current city and address, for weather or nearby questions.", [:], required: []),
        tool("remember", "Saves a fact for future conversations when the user asks to remember it.", [
            "note": ("STRING", "The fact, in the user's language."),
        ], required: ["note"]),
        tool("forget", "Deletes saved facts that contain the given words.", [
            "text": ("STRING", "Words from the saved fact."),
        ], required: ["text"]),
        tool("control_camera", "Turns the phone's flashlight or 2x zoom on or off.", [
            "flashlight": ("BOOLEAN", "true for on, false for off."),
            "zoom": ("BOOLEAN", "true for 2x, false for normal."),
        ], required: []),
        tool("set_mode", "Turns an automatic mode on or off when the user asks.", [
            "translator": ("BOOLEAN", "Automatic translation of foreign text in view."),
            "commentary": ("BOOLEAN", "Automatic spoken description of the scene."),
        ], required: []),
        tool("read_label", "Reads the exact text, model number, serial number, error code, barcode or QR code now in view. More precise than looking at the video.", [:], required: []),
        tool("show_steps", "Shows short numbered steps on the phone screen while you guide the user by voice.", [
            "title": ("STRING", "What is being fixed or set up."),
            "steps": ("STRING", "The steps in the user's language, one per line, without numbers."),
        ], required: ["title", "steps"]),
    ]

    private static func tool(
        _ name: String, _ description: String, _ fields: [String: (String, String)], required: [String]
    ) -> [String: Any] {
        var tool: [String: Any] = ["name": name, "description": description]
        if !fields.isEmpty {
            var parameters: [String: Any] = [
                "type": "OBJECT",
                "properties": fields.mapValues { ["type": $0.0, "description": $0.1] },
            ]
            if !required.isEmpty { parameters["required"] = required }
            tool["parameters"] = parameters
        }
        return tool
    }

    // MARK: - Bajarish

    func run(_ call: ToolCall) async -> Outcome {
        do {
            switch call.name {
            case "set_timer": return try await setTimer(call)
            case "set_reminder": return try await setReminder(call)
            case "create_event": return try await createEvent(call)
            case "read_calendar": return try await readCalendar(call)
            case "open_map": return try await openMap(call.text("place"))
            case "call": return try await phone(call.text("who"))
            case "write_message": return try await message(call.text("who"), call.text("text"))
            case "get_location": return try await location()
            case "remember":
                let note = call.text("note")
                memory.add(note)
                return .init(result: "Saqlandi.", receipt: "Eslab qoldim: \(note)")
            case "forget":
                let count = call.text("text").isEmpty ? 0 : memory.forget(call.text("text"))
                return .init(result: "O'chirildi: \(count) ta.", receipt: count > 0 ? "Xotiradan o'chirildi" : nil)
            case "control_camera":
                return .init(result: onCamera?(call.args["flashlight"] as? Bool, call.args["zoom"] as? Bool) ?? "Kamera yopiq.")
            case "set_mode":
                return .init(result: onMode?(call.args["translator"] as? Bool, call.args["commentary"] as? Bool) ?? "Xato.")
            case "read_label":
                guard let reading = await onRead?() else { throw fail("kamera yopiq.") }
                guard !reading.isEmpty else {
                    throw fail("yozuv o'qilmadi. Yaqinroq keltirish, qimirlatmaslik yoki chiroqni yoqishni so'rang.")
                }
                return .init(result: String(reading.summary.prefix(2_000)))
            case "show_steps":
                let steps = Self.steps(call.text("steps"))
                guard !steps.isEmpty else { throw fail("qadamlar yo'q.") }
                let list = steps.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
                return .init(result: "Ekranda ko'rsatildi. Endi birinchi qadamni ayting va javobini kuting.",
                             receipt: "\(call.text("title"))\n\(list)")
            default: return .init(result: "Xato: bunday ish yo'q.")
            }
        } catch {
            return .init(result: "Xato, bajarilmadi: \(error.localizedDescription)")
        }
    }

    private func fail(_ text: String) -> ClaudeClient.Failure { .init(text: text) }

    static func steps(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline)
            .map { $0.replacingOccurrences(of: #"^\s*(\d+[.)]|[-•*])\s*"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .prefix(10).map { $0 }
    }

    static func date(_ text: String, calendar: Calendar = .current) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        for format in ["yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: text) { return date }
        }
        return nil
    }

    private func future(_ text: String) throws -> Date {
        guard let date = Self.date(text) else { throw fail("vaqt tushunarsiz, foydalanuvchidan aniq vaqtni so'rang.") }
        guard date > Date() else { throw fail("bu vaqt o'tib ketgan, foydalanuvchidan aniqlashtiring.") }
        return date
    }

    private func show(_ date: Date) -> String { date.formatted(date: .abbreviated, time: .shortened) }

    private func setTimer(_ call: ToolCall) async throws -> Outcome {
        guard let minutes = call.number("minutes"), minutes > 0, minutes <= 1_440 else {
            throw fail("taymer 1 daqiqadan 24 soatgacha bo'ladi.")
        }
        let center = UNUserNotificationCenter.current()
        guard try await center.requestAuthorization(options: [.alert, .sound]) else {
            throw fail("bildirishnomaga ruxsat berilmagan.")
        }
        let content = UNMutableNotificationContent()
        content.title = "Taymer tugadi"
        content.body = call.text("title").isEmpty ? "Vaqt bo'ldi" : call.text("title")
        content.sound = .default
        try await center.add(UNNotificationRequest(
            identifier: UUID().uuidString, content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(1, minutes * 60), repeats: false)))
        let ends = Date().addingTimeInterval(minutes * 60).formatted(date: .omitted, time: .shortened)
        return .init(result: "Taymer qo'yildi, \(ends) da jiringlaydi.", receipt: "Taymer: \(ends)")
    }

    private func setReminder(_ call: ToolCall) async throws -> Outcome {
        let due = call.text("time").isEmpty ? nil : try future(call.text("time"))
        guard try await store.requestFullAccessToReminders() else { throw fail("Eslatmalarga ruxsat berilmagan.") }
        guard let list = store.defaultCalendarForNewReminders() else { throw fail("Eslatmalar ro'yxati topilmadi.") }
        let reminder = EKReminder(eventStore: store)
        reminder.title = call.text("title")
        reminder.calendar = list
        if let due {
            reminder.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: due)
            reminder.addAlarm(EKAlarm(absoluteDate: due))
        }
        try store.save(reminder, commit: true)
        let when = due.map { ", \(show($0))" } ?? ""
        return .init(result: "Eslatma qo'yildi\(when).", receipt: "Eslatma: \(reminder.title ?? "")\(when)")
    }

    private func createEvent(_ call: ToolCall) async throws -> Outcome {
        let start = try future(call.text("time"))
        guard try await store.requestFullAccessToEvents() else { throw fail("Kalendarga ruxsat berilmagan.") }
        guard let calendar = store.defaultCalendarForNewEvents else { throw fail("Kalendar topilmadi.") }
        let event = EKEvent(eventStore: store)
        event.title = call.text("title")
        event.startDate = start
        event.endDate = start.addingTimeInterval(max(5, call.number("minutes") ?? 60) * 60)
        if !call.text("place").isEmpty { event.location = call.text("place") }
        event.calendar = calendar
        event.addAlarm(EKAlarm(relativeOffset: -1_800))
        try store.save(event, span: .thisEvent, commit: true)
        return .init(
            result: "Kalendarga yozildi: \(show(start)). 30 daqiqa oldin eslatadi.",
            receipt: "Kalendar: \(event.title ?? ""), \(show(start))")
    }

    private func readCalendar(_ call: ToolCall) async throws -> Outcome {
        guard let day = Self.date(call.text("day")) else { throw fail("sana tushunarsiz.") }
        guard try await store.requestFullAccessToEvents() else { throw fail("Kalendarga ruxsat berilmagan.") }
        let start = Calendar.current.startOfDay(for: day)
        let end = Calendar.current.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        let events = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
        guard !events.isEmpty else { return .init(result: "Bu kunda hech narsa yozilmagan.") }
        let lines = events.prefix(15).map { event in
            let time = event.isAllDay ? "kun bo'yi" : event.startDate.formatted(date: .omitted, time: .shortened)
            return "\(time): \(event.title ?? "nomsiz")"
        }
        return .init(result: lines.joined(separator: "; "))
    }

    private func open(_ url: URL?) async throws {
        guard let url else { throw fail("manzil noto'g'ri.") }
        guard UIApplication.shared.applicationState == .active else {
            throw fail("telefon ekrani yopiq, ilova oldinda turishi kerak.")
        }
        guard await UIApplication.shared.open(url) else { throw fail("ilova ochilmadi.") }
    }

    private func openMap(_ place: String) async throws -> Outcome {
        guard !place.isEmpty else { throw fail("joy nomi yo'q.") }
        let yandex = Self.link("yandexmaps://maps.yandex.ru/", ["text": place])
        if let yandex, UIApplication.shared.canOpenURL(yandex) {
            try await open(yandex)
        } else {
            try await open(Self.link("https://maps.apple.com/", ["daddr": place]))
        }
        return .init(result: "Xarita ochildi.", receipt: "Xarita: \(place)")
    }

    static func link(_ base: String, _ query: [String: String]) -> URL? {
        var parts = URLComponents(string: base)
        parts?.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        return parts?.url
    }

    private func phone(_ who: String) async throws -> Outcome {
        let target = try await number(for: who)
        try await open(URL(string: "tel:\(target.number)"))
        return .init(
            result: "Qo'ng'iroq oynasi ochildi: \(target.name). Foydalanuvchi ekranda tasdiqlaydi.",
            receipt: "Qo'ng'iroq: \(target.name)")
    }

    private func message(_ who: String, _ text: String) async throws -> Outcome {
        let target = try await number(for: who)
        guard let body = text.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { throw fail("matn noto'g'ri.") }
        try await open(URL(string: "sms:\(target.number)&body=\(body)"))
        return .init(
            result: "Xabar qoralamasi ochildi: \(target.name). Hali yuborilmadi, foydalanuvchi o'zi yuboradi.",
            receipt: "Xabar qoralamasi: \(target.name)")
    }

    static func digits(_ text: String) -> String? {
        let kept = text.filter { $0.isASCII && ($0.isNumber || $0 == "+") }
        let other = text.contains { $0.isLetter }
        return !other && kept.filter(\.isNumber).count >= 3 ? kept : nil
    }

    private func number(for who: String) async throws -> (name: String, number: String) {
        if let digits = Self.digits(who) { return (digits, digits) }
        guard !who.isEmpty else { throw fail("kimga ekani aytilmadi.") }
        let contacts = CNContactStore()
        guard try await contacts.requestAccess(for: .contacts) else { throw fail("Kontaktlarga ruxsat berilmagan.") }
        let keys = [CNContactFormatter.descriptorForRequiredKeys(for: .fullName), CNContactPhoneNumbersKey as CNKeyDescriptor]
        let found = try contacts.unifiedContacts(matching: CNContact.predicateForContacts(matchingName: who), keysToFetch: keys)
            .compactMap { contact -> (name: String, number: String)? in
                guard let raw = contact.phoneNumbers.first?.value.stringValue, let number = Self.digits(raw) else { return nil }
                return (CNContactFormatter.string(from: contact, style: .fullName) ?? who, number)
            }
        guard let first = found.first else { throw fail("\(who) kontaktlarda topilmadi.") }
        guard found.count == 1 else {
            throw fail("bir nechta kontakt topildi: \(found.prefix(5).map(\.name).joined(separator: ", ")). Qaysi biri ekanini so'rang.")
        }
        return first
    }

    // MARK: - Joylashuv

    private func location() async throws -> Outcome {
        guard locationWaiter == nil else { throw fail("joylashuv hozir aniqlanmoqda.") }
        locator.delegate = self
        locator.desiredAccuracy = kCLLocationAccuracyHundredMeters
        let found: CLLocation? = await withCheckedContinuation { waiter in
            locationWaiter = waiter
            switch locator.authorizationStatus {
            case .notDetermined: locator.requestWhenInUseAuthorization()
            case .denied, .restricted: finishLocation(nil)
            default: locator.requestLocation()
            }
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                self?.finishLocation(nil)
            }
        }
        guard let found else { throw fail("joylashuv aniqlanmadi yoki ruxsat berilmagan. Shahar nomini so'rang.") }
        let place = try? await CLGeocoder().reverseGeocodeLocation(found).first
        let parts = [place?.country, place?.locality, place?.subLocality, place?.thoroughfare].compactMap { $0 }
        let near = String(format: "%.3f, %.3f", found.coordinate.latitude, found.coordinate.longitude)
        return .init(result: parts.isEmpty ? near : "\(parts.joined(separator: ", ")) (\(near))")
    }

    private func finishLocation(_ location: CLLocation?) {
        locationWaiter?.resume(returning: location)
        locationWaiter = nil
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            guard self.locationWaiter != nil else { return }
            switch self.locator.authorizationStatus {
            case .authorizedAlways, .authorizedWhenInUse: self.locator.requestLocation()
            case .denied, .restricted: self.finishLocation(nil)
            default: break
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let last = locations.last
        Task { @MainActor in self.finishLocation(last) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.finishLocation(nil) }
    }
}
