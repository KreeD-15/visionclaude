import MWDATCore
import SwiftUI

@main
struct KozoynakApp: App {
    @StateObject private var session = SessionModel()

    init() {
        do {
            try Wearables.configure()
        } catch {
            print("[App] Meta SDK sozlanmadi: \(error)")
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(session)
                .preferredColorScheme(.dark)
                .onOpenURL { url in
                    // Meta AI ilovasidan ro'yxatdan o'tish / ruxsat javobi
                    let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
                    guard items?.contains(where: { $0.name == "metaWearablesAction" }) == true else { return }
                    Task {
                        do {
                            _ = try await Wearables.shared.handleUrl(url)
                        } catch {
                            session.errorMessage = "Meta AI javobi: \(error.localizedDescription)"
                        }
                    }
                }
        }
    }
}
