import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var session: SessionModel
    @State private var sheet: Sheet?

    enum Sheet: String, Identifiable {
        case settings, history
        var id: String { rawValue }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Ko'zoynak AI").font(.headline)
                Spacer()
                Button { sheet = .history } label: { Image(systemName: "text.bubble") }
                    .accessibilityLabel("Suhbatlar")
                Button { sheet = .settings } label: { Image(systemName: "slider.horizontal.3") }
                    .accessibilityLabel("Sozlamalar")
            }
            .buttonStyle(RoundButton(size: 44))

            Spacer(minLength: 24)
            lenses
            Spacer(minLength: 24)

            Text("Ko'rsating, so'rang, buyuring")
                .font(.system(size: 34, weight: .bold)).fontWidth(.expanded)
                .fixedSize(horizontal: false, vertical: true)
            Text("Istalgan savolga javob beradi, eslatma qo'yadi, yo'l ochadi, qo'ng'iroqni tayyorlaydi.")
                .font(.body).foregroundStyle(Theme.mist.opacity(0.75))
                .padding(.top, 8)

            brainPicker.padding(.top, 24)

            Button {
                if session.geminiKey.isEmpty { sheet = .settings } else { Task { await session.start() } }
            } label: {
                Text(session.geminiKey.isEmpty ? "Gemini kalitini kiritish" : "Boshlash")
            }
            .buttonStyle(PrimaryButton())
            .padding(.top, 16)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
        .sheet(item: $sheet) { item in
            switch item {
            case .settings: SettingsView()
            case .history: HistoryView()
            }
        }
        .onAppear {
            #if DEBUG
            if ProcessInfo.processInfo.environment["DEMO"] == "settings" { sheet = .settings }
            #endif
        }
    }

    /// Har bir linza bosiladi: chapi kamerani, o'ngi mikrofonni almashtiradi.
    private var lenses: some View {
        HStack(spacing: 0) {
            lens(icon: glassesCamera ? "eyeglasses" : "iphone", title: "Ko'radi",
                 value: glassesCamera ? "Ko'zoynak" : "iPhone", color: Theme.sky) {
                if session.source == .phone && !session.glasses.isRegistered {
                    session.notice = "Ko'zoynak kamerasi hali ulanmagan. Sozlamalardan ulang."
                } else {
                    session.source = glassesCamera ? .phone : .glasses
                }
            }
            Capsule().fill(Theme.rim).frame(width: 18, height: 7).offset(y: -26)
            lens(icon: "waveform", title: "Eshitadi",
                 value: session.useGlassesMic ? "Ko'zoynak" : "iPhone", color: Theme.marigold) {
                session.useGlassesMic.toggle()
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var glassesCamera: Bool { session.source == .glasses && session.glasses.isRegistered }

    private func lens(
        icon: String, title: String, value: String, color: Color, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 30, weight: .medium)).foregroundStyle(color)
                    .frame(height: 38)
                Text(value).font(.headline)
                Text(title).font(.footnote).foregroundStyle(Theme.mist.opacity(0.7))
            }
            .frame(maxWidth: .infinity)
            .frame(height: 148)
            .background(Theme.lens, in: LensShape())
            .overlay(LensShape().stroke(Theme.rim, lineWidth: 5))
            .contentShape(LensShape())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title): \(value)")
        .accessibilityHint("Almashtirish uchun bosing")
    }

    private var brainPicker: some View {
        HStack {
            Text("Kim javob beradi")
            Spacer()
            Menu {
                Picker("Kim javob beradi", selection: brainChoice) {
                    ForEach(Brain.allCases) { Text($0.title).tag($0) }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(session.brain.title).fontWeight(.semibold)
                    Image(systemName: "chevron.up.chevron.down").font(.caption)
                }
                .frame(minHeight: 44)
            }
        }
    }

    private var brainChoice: Binding<Brain> {
        Binding {
            session.brain
        } set: { brain in
            if brain == .claude && session.claudeKey.isEmpty {
                session.notice = "Claude uchun sozlamalarda Claude API kalitini kiriting."
            } else {
                session.brain = brain
            }
        }
    }
}
