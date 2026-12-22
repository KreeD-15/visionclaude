import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var session: SessionModel
    @State private var showSettings = false

    var body: some View {
        VStack(spacing: 12) {
            header
            previewBox
            if let error = session.errorMessage { errorBox(error) }
            transcript
            controls
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
        .background(Color.black.ignoresSafeArea())
        .sheet(isPresented: $showSettings) { SettingsView() }
        .onAppear { if session.apiKey.isEmpty { showSettings = true } }
    }

    private var header: some View {
        HStack {
            Circle().fill(statusColor).frame(width: 10, height: 10)
            Text(statusText).font(.headline)
            Spacer()
            Button { showSettings = true } label: {
                Image(systemName: "gearshape.fill").font(.title3).frame(width: 44, height: 44)
            }
            .accessibilityLabel("Sozlamalar")
        }
    }

    private var previewBox: some View {
        ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: 16).fill(Color(white: 0.1))
            if let image = session.preview {
                Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "eyeglasses").font(.largeTitle)
                    Text(session.phase == .idle ? "Boshlash uchun pastdagi tugmani bosing" : "Kamera kutilmoqda")
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if session.phase != .idle {
                Text("\(session.cameraStatus)\nMikrofon: \(session.micName) · \(session.framesSent) kadr")
                    .font(.caption)
                    .padding(8)
                    .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 8))
                    .padding(8)
            }
        }
        .frame(maxHeight: 360)
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private func errorBox(_ text: String) -> some View {
        HStack(alignment: .top) {
            Text(text).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
            Button { session.errorMessage = nil } label: { Image(systemName: "xmark").padding(4) }
                .accessibilityLabel("Yopish")
        }
        .padding(12)
        .background(Color.red.opacity(0.3), in: RoundedRectangle(cornerRadius: 12))
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(session.transcript) { line in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(line.role == .user ? "Siz" : "Gemini")
                                .font(.caption.bold())
                                .foregroundStyle(line.role == .user ? Color.secondary : Color.orange)
                            Text(line.text).textSelection(.enabled)
                        }
                        .id(line.id)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: session.transcript) { _, lines in
                if let id = lines.last?.id { proxy.scrollTo(id, anchor: .bottom) }
            }
        }
    }

    private var controls: some View {
        VStack(spacing: 12) {
            if session.phase == .idle {
                Picker("Rejim", selection: $session.mode) {
                    ForEach(AssistantMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Picker("Kamera", selection: $session.source) {
                    ForEach(FrameSource.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            HStack(spacing: 12) {
                if session.phase == .live {
                    Button { session.isMuted.toggle() } label: {
                        Image(systemName: session.isMuted ? "mic.slash.fill" : "mic.fill")
                            .frame(width: 52, height: 52)
                            .background(Color(white: 0.2), in: Circle())
                    }
                    .accessibilityLabel(session.isMuted ? "Mikrofonni yoqish" : "Mikrofonni o'chirish")
                    Button { session.ask("Hozir nima ko'ryapsan?") } label: {
                        Image(systemName: "eye.fill")
                            .frame(width: 52, height: 52)
                            .background(Color(white: 0.2), in: Circle())
                    }
                    .accessibilityLabel("Nima ko'ryapsan deb so'rash")
                }
                Button {
                    if session.phase == .idle { Task { await session.start() } } else { session.stop() }
                } label: {
                    Text(session.phase == .idle ? "Boshlash" : "To'xtatish")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(session.phase == .idle ? Color.blue : Color.red, in: Capsule())
                }
            }
        }
    }

    private var statusText: String {
        switch session.phase {
        case .idle: return "Tayyor"
        case .connecting: return "Ulanmoqda"
        case .live:
            if session.isMuted { return "Mikrofon o'chiq" }
            return session.micReady ? "Eshityapman" : "Mikrofon ulanmoqda"
        }
    }

    private var statusColor: Color {
        switch session.phase {
        case .idle: return .gray
        case .connecting: return .yellow
        case .live: return session.isMuted || !session.micReady ? .orange : .green
        }
    }
}
