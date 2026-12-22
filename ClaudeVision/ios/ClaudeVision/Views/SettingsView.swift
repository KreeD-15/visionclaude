import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var session: SessionModel
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var glassesError: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("Gemini API kaliti", text: $key)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Link("Bepul kalit olish", destination: URL(string: "https://aistudio.google.com/apikey")!)
                } header: {
                    Text("Gemini")
                } footer: {
                    Text("Kalit faqat shu telefonda saqlanadi. Bepul tarifda Google yuborilgan ovoz va rasmlardan xizmatini yaxshilash uchun foydalanishi mumkin.")
                }

                Section {
                    LabeledContent("Holati", value: glassesStatus)
                    if session.glasses.isRegistered {
                        Button("Uzish", role: .destructive) { run { try await session.glasses.unregister() } }
                    } else {
                        Button("Ko'zoynakni ulash") { run { try await session.glasses.register() } }
                    }
                    if let glassesError { Text(glassesError).foregroundStyle(.red) }
                } header: {
                    Text("Ko'zoynak")
                } footer: {
                    Text("Avval Meta AI ilovasida Developer Mode yoqilgan bo'lishi kerak.")
                }

                Section {
                    Picker("Model", selection: $session.model) {
                        ForEach(LiveModel.allCases) { Text($0.title).tag($0) }
                    }
                    Toggle("Ko'zoynak mikrofoni", isOn: $session.useGlassesMic)
                } header: {
                    Text("Suhbat")
                } footer: {
                    Text("Kamera uzilib qolsa, ko'zoynak mikrofonini o'chirib ko'ring. O'zgarishlar keyingi \"Boshlash\"da ishlaydi.")
                }
            }
            .navigationTitle("Sozlamalar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Tayyor") {
                        session.saveKey(key)
                        dismiss()
                    }
                }
            }
        }
        .onAppear { key = session.apiKey }
        .preferredColorScheme(.dark)
    }

    private var glassesStatus: String {
        guard session.glasses.isRegistered else { return "Ulanmagan" }
        return session.glasses.hasDevice ? "Ulangan" : "Ro'yxatda, ko'zoynak ko'rinmayapti"
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        // Meta AI ilovasiga o'tishdan oldin yozilgan kalit yo'qolmasin.
        if key != session.apiKey { session.saveKey(key) }
        glassesError = nil
        Task { @MainActor in
            do { try await action() } catch { glassesError = error.localizedDescription }
        }
    }
}
