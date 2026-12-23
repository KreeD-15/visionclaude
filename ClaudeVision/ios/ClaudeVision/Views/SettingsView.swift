import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var session: SessionModel
    @Environment(\.dismiss) private var dismiss
    @State private var gemini = ""
    @State private var claude = ""
    @State private var geminiCheck: Check = .none
    @State private var claudeCheck: Check = .none
    @State private var glassesError: String?

    enum Check: Equatable {
        case none, running, good, bad(String)
    }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    geminiSection
                    claudeSection
                    glassesSection
                    voiceSection
                    MemorySection(memory: session.memory)
                }
                .listRowBackground(Theme.lens)
            }
            .scrollContentBackground(.hidden)
            .background(Theme.ink)
            .navigationTitle("Sozlamalar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Saqlash") {
                        save()
                        dismiss()
                    }
                }
            }
        }
        .onAppear {
            gemini = session.geminiKey
            claude = session.claudeKey
        }
        .onDisappear(perform: save)
        .preferredColorScheme(.dark)
    }

    private var geminiSection: some View {
        Section {
            keyField("Gemini API kaliti", text: $gemini, check: $geminiCheck)
            checkRow(geminiCheck, disabled: gemini.isEmpty) {
                check($geminiCheck) { try await GeminiLiveClient.checkKey(trimmed(gemini)) }
            }
            Picker("Model", selection: $session.model) {
                ForEach(LiveModel.allCases) { Text($0.title).tag($0) }
            }
            UsageRow(usage: session.usage)
            Link("Bepul kalit olish", destination: URL(string: "https://aistudio.google.com/apikey")!)
        } header: {
            Text("Gemini")
        } footer: {
            Text("Eshitish va gapirish uchun kerak. Bepul tarifda Google yuborilgan ovoz va rasmlardan xizmatini yaxshilash uchun foydalanishi mumkin.")
        }
    }

    private var claudeSection: some View {
        Section {
            keyField("Claude API kaliti", text: $claude, check: $claudeCheck)
            checkRow(claudeCheck, disabled: claude.isEmpty) {
                check($claudeCheck) { try await ClaudeClient(apiKey: trimmed(claude), model: "").checkKey() }
            }
            Picker("Model", selection: $session.claudeModel) {
                ForEach(ClaudeModel.allCases) { Text("\($0.title), \($0.note.lowercased())").tag($0) }
            }
            .pickerStyle(.navigationLink)
            Link("Kalit olish", destination: URL(string: "https://platform.claude.com/settings/keys")!)
        } header: {
            Text("Claude")
        } footer: {
            Text("Ixtiyoriy. Tanlansa, savolni Gemini eshitadi, javobni Claude rasmga qarab beradi. Har savol API balansidan yechiladi, Claude obunasi bunga kirmaydi.")
        }
    }

    private var glassesSection: some View {
        Section {
            statusRow("Meta AI ruxsati", ok: session.glasses.isRegistered, good: "Berilgan", bad: "Yo'q")
            statusRow("Ko'zoynak", ok: session.glasses.hasDevice, good: "Ko'rinyapti", bad: "Ko'rinmayapti")
            if session.glasses.isRegistered {
                Button("Ko'zoynakni uzish", role: .destructive) { glasses { try await session.glasses.unregister() } }
            } else {
                Button("Ko'zoynakni ulash") { glasses { try await session.glasses.register() } }
            }
            if let glassesError { Text(glassesError).foregroundStyle(Theme.coral) }
            DisclosureGroup("Meta AI xato bersa") {
                VStack(alignment: .leading, spacing: 12) {
                    help("Device not connected", "Ko'zoynakni g'ilofdan olib, taqing. Meta AI'da ulangan deb chiqqach, qayta bosing.")
                    help("This app can't connect to your glasses", "Meta AI'da Developer Mode o'chiq. App Info ichida versiya ustiga 5 marta bosib yoqing.")
                    help("Developer mode needs a verified account", "Wearables Developer Center'da shaxsiy Meta akkaunt bog'lanmagan. Member qatorida Connected chiqishi kerak.")
                }
                .padding(.vertical, 8)
            }
        } header: {
            Text("Ko'zoynak kamerasi")
        } footer: {
            Text("Ko'zoynakning mikrofoni va dinamigi bu ruxsatsiz ham, oddiy Bluetooth orqali ishlaydi.")
        }
    }

    private var voiceSection: some View {
        Section {
            Picker("Ovoz", selection: $session.voice) {
                ForEach(Voice.allCases) { Text($0.title).tag($0) }
            }
            Picker("Gapni kutish", selection: $session.pause) {
                ForEach(Pause.allCases) { Text($0.title).tag($0) }
            }
            Toggle("Internetdan qidirish", isOn: $session.webSearch)
            Toggle("Ko'zoynak mikrofoni", isOn: $session.useGlassesMic)
            Toggle("Avto-tarjimon", isOn: $session.translator)
            Toggle("Jonli sharh", isOn: $session.commentary)
        } header: {
            Text("Suhbat")
        } footer: {
            Text("Gapingizni tugatmasdan javob bersa, uzoqroq kutishni tanlang. Avto-tarjimon chet tilidagi yozuvga qarasangiz, o'zbekchasini aytadi. Jonli sharh yoqilsa, manzara o'zgarganda ko'rganini so'ramasangiz ham aytadi.")
        }
    }

    // MARK: - Qismlar

    private func keyField(_ title: String, text: Binding<String>, check: Binding<Check>) -> some View {
        SecureField(title, text: text)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .onChange(of: text.wrappedValue) { check.wrappedValue = .none }
    }

    private func checkRow(_ state: Check, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                switch state {
                case .none: Text("Kalitni tekshirish")
                case .running:
                    Text("Tekshirilmoqda")
                    Spacer()
                    ProgressView()
                case .good: Label("Kalit ishlayapti", systemImage: "checkmark.circle.fill")
                case .bad(let reason): Text(reason).foregroundStyle(Theme.coral)
                }
            }
        }
        .disabled(disabled || state == .running)
    }

    private func statusRow(_ title: String, ok: Bool, good: String, bad: String) -> some View {
        LabeledContent(title) {
            Text(ok ? good : bad).foregroundStyle(ok ? Theme.sky : Theme.marigold)
        }
    }

    private func help(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.subheadline.weight(.semibold))
            Text(text).font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func save() {
        guard trimmed(gemini) != session.geminiKey || trimmed(claude) != session.claudeKey else { return }
        session.save(gemini: gemini, claude: claude)
    }

    private func check(_ state: Binding<Check>, _ work: @escaping () async throws -> Void) {
        state.wrappedValue = .running
        Task { @MainActor in
            do {
                try await work()
                state.wrappedValue = .good
            } catch {
                state.wrappedValue = .bad(error.localizedDescription)
            }
        }
    }

    private func glasses(_ action: @escaping @MainActor () async throws -> Void) {
        save()
        glassesError = nil
        Task { @MainActor in
            do { try await action() } catch { glassesError = error.localizedDescription }
        }
    }
}

private struct MemorySection: View {
    @ObservedObject var memory: Memory

    var body: some View {
        Section {
            if memory.notes.isEmpty {
                Text("Hali hech narsa yo'q").foregroundStyle(.secondary)
            }
            ForEach(memory.notes, id: \.self) { Text($0) }
                .onDelete(perform: memory.remove)
        } header: {
            Text("Eslab qolganlari")
        } footer: {
            Text("\"Eslab qol\" desangiz, shu yerga yoziladi va har suhbatda ishlatiladi. O'chirish uchun chapga suring.")
        }
    }
}

private struct UsageRow: View {
    @ObservedObject var usage: Usage

    var body: some View {
        LabeledContent("Bugun gaplashildi", value: "\(usage.seconds / 60) daqiqa")
        LabeledContent("Kunlik limit yangilanadi", value: Usage.nextReset().formatted(date: .omitted, time: .shortened))
    }
}
