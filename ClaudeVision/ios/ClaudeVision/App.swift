import AppIntents
import MWDATCore
import SwiftUI

@main
struct KozoynakApp: App {
    @StateObject private var session = SessionModel()
    @ObservedObject private var launcher = Launcher.shared

    init() {
        do {
            try Wearables.configure()
        } catch {
            print("[App] Meta SDK sozlanmadi: \(error)")
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(session)
                .environmentObject(session.history)
                .preferredColorScheme(.dark)
                .tint(Theme.sky)
                .onOpenURL(perform: open)
                .task(id: launcher.requests) {
                    if launcher.requests > 0 { await session.start() }
                }
        }
    }

    /// Meta AI ilovasidan ro'yxatdan o'tish yoki ruxsat javobi.
    private func open(_ url: URL) {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        guard items?.contains(where: { $0.name == "metaWearablesAction" }) == true else { return }
        Task {
            do {
                _ = try await Wearables.shared.handleUrl(url)
            } catch {
                session.notice = "Meta AI ulanishni tasdiqlamadi: \(error.localizedDescription)"
            }
        }
    }
}

@MainActor
final class Launcher: ObservableObject {
    static let shared = Launcher()
    @Published var requests = 0
}

/// Action button, Siri yoki "Быстрые команды" orqali suhbatni bitta bosishda boshlaydi.
struct StartTalkIntent: AppIntent {
    static let title: LocalizedStringResource = "Suhbatni boshlash"
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        Launcher.shared.requests += 1
        return .result()
    }
}

struct KozoynakShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartTalkIntent(),
            phrases: ["Start \(.applicationName)", "Open \(.applicationName) talk"],
            shortTitle: "Suhbatni boshlash",
            systemImageName: "eyeglasses")
    }
}
