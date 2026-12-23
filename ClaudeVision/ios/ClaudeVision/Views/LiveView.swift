import AVFoundation
import SwiftUI

struct LiveView: View {
    @EnvironmentObject private var session: SessionModel
    @State private var typing = false
    @State private var draft = ""
    @State private var showTranscript = false
    @FocusState private var focused: Bool

    var body: some View {
        ZStack {
            camera
            LinearGradient(
                stops: [
                    .init(color: Theme.ink.opacity(0.85), location: 0),
                    .init(color: .clear, location: 0.2),
                    .init(color: .clear, location: 0.42),
                    .init(color: Theme.ink.opacity(0.92), location: 0.78),
                    .init(color: Theme.ink, location: 1),
                ], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .allowsHitTesting(false)

            VStack(spacing: 0) {
                header
                HStack {
                    Spacer()
                    tools
                }
                .padding(.top, 12)
                Spacer(minLength: 12)
                caption
                prompts.padding(.top, 16)
                if typing { composer.padding(.top, 12) }
                controls.padding(.top, 16)
            }
            .padding(.bottom, 8)
        }
        .sheet(isPresented: $showTranscript) { TranscriptSheet(lines: session.transcript) }
    }

    @ViewBuilder private var camera: some View {
        if session.activeSource == .phone && session.preview == nil {
            PhonePreview(session: session.phone.session).ignoresSafeArea()
        } else if let image = session.preview {
            // Rasm ekran o'lchamini o'zgartirib yubormasligi uchun fon sifatida.
            Color.clear.overlay { Image(uiImage: image).resizable().scaledToFill() }.clipped().ignoresSafeArea()
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            GlassesMark(seeing: session.fps > 0, voice: voiceColor, level: voiceLevel, height: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(status).font(.headline)
                Text(detail).font(.caption).monospacedDigit().foregroundStyle(Theme.mist.opacity(0.8)).lineLimit(1)
            }
            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .accessibilityElement(children: .combine)
    }

    private var tools: some View {
        VStack(spacing: 10) {
            if session.activeSource == .phone {
                Button { session.torch.toggle() } label: {
                    Image(systemName: session.torch ? "flashlight.on.fill" : "flashlight.off.fill")
                }
                .buttonStyle(RoundButton(active: session.torch))
                .accessibilityLabel(session.torch ? "Chiroqni o'chirish" : "Chiroqni yoqish")

                Button { session.zoomed.toggle() } label: { Text(session.zoomed ? "2x" : "1x") }
                    .buttonStyle(RoundButton(active: session.zoomed))
                    .accessibilityLabel(session.zoomed ? "Kattalashtirishni bekor qilish" : "Ikki marta kattalashtirish")
            }
            Button { Task { await session.switchCamera() } } label: {
                Image(systemName: session.activeSource == .glasses ? "iphone" : "eyeglasses")
            }
            .buttonStyle(RoundButton())
            .accessibilityLabel(session.activeSource == .glasses ? "iPhone kamerasiga o'tish" : "Ko'zoynak kamerasiga o'tish")

            Button {
                session.translator.toggle()
                session.notice = session.translator
                    ? "Avto-tarjimon yoqildi: chet tilidagi yozuvga qarang, o'zbekcha aytadi."
                    : "Avto-tarjimon o'chirildi."
            } label: { Image(systemName: "character.bubble.fill") }
                .buttonStyle(RoundButton(active: session.translator))
                .accessibilityLabel(session.translator ? "Avto-tarjimonni o'chirish" : "Avto-tarjimonni yoqish")

            Button {
                session.commentary.toggle()
                session.notice = session.commentary
                    ? "Jonli sharh yoqildi: manzara o'zgarsa, o'zi aytib beradi."
                    : "Jonli sharh o'chirildi."
            } label: { Image(systemName: "quote.bubble.fill") }
                .buttonStyle(RoundButton(active: session.commentary))
                .accessibilityLabel(session.commentary ? "Jonli sharhni o'chirish" : "Jonli sharhni yoqish")
        }
        .padding(.trailing, 16)
    }

    private var caption: some View {
        Button { showTranscript = true } label: {
            VStack(alignment: .leading, spacing: 8) {
                if let asked = session.transcript.last(where: { $0.role == .user }) {
                    Text(asked.text).font(.subheadline).foregroundStyle(Theme.sky).lineLimit(2)
                }
                if let last = session.transcript.last, last.role != .user {
                    Text(last.text).font(.title3.weight(.medium)).lineLimit(9).truncationMode(.head)
                    if last.role == .claude {
                        Text("Claude javobi").font(.caption).foregroundStyle(Theme.marigold)
                    }
                } else if session.transcript.isEmpty {
                    Text(session.phase == .live ? "So'rang yoki pastdan tanlang" : "Ulanmoqda, bir oz kuting")
                        .font(.title3.weight(.medium))
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
        .disabled(session.transcript.isEmpty)
    }

    private var prompts: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(QuickAsk.allCases) { item in
                    Button(item.title) { session.ask(item.prompt, shown: item.title) }
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .background(Theme.lens, in: Capsule())
                }
            }
            .padding(.horizontal, 20)
        }
        .buttonStyle(.plain)
        .disabled(session.phase != .live)
    }

    private var composer: some View {
        HStack(spacing: 8) {
            TextField("Savolingizni yozing", text: $draft)
                .focused($focused)
                .submitLabel(.send)
                .onSubmit(send)
                .padding(.horizontal, 16)
                .frame(minHeight: 48)
                .background(Theme.lens, in: Capsule())
            Button(action: send) { Image(systemName: "arrow.up") }
                .buttonStyle(RoundButton(active: !draft.isEmpty))
                .accessibilityLabel("Yuborish")
        }
        .padding(.horizontal, 20)
    }

    private var controls: some View {
        HStack(spacing: 12) {
            Button { session.isMuted.toggle() } label: {
                Image(systemName: session.isMuted ? "mic.slash.fill" : "mic.fill")
            }
            .buttonStyle(RoundButton(active: session.isMuted, size: 60))
            .accessibilityLabel(session.isMuted ? "Mikrofonni yoqish" : "Mikrofonni o'chirish")

            Button {
                typing.toggle()
                focused = typing
            } label: { Image(systemName: "keyboard") }
                .buttonStyle(RoundButton(active: typing, size: 60))
                .accessibilityLabel("Yozib so'rash")

            Button { session.stop() } label: {
                Text("Tugatish").font(.headline).foregroundStyle(Theme.ink)
                    .frame(maxWidth: .infinity, minHeight: 60)
                    .background(Theme.coral, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 20)
    }

    private func send() {
        guard session.phase == .live else { return }
        session.ask(draft)
        draft = ""
        focused = false
        typing = false
    }

    private var status: String {
        switch session.activity {
        case .connecting: return "Ulanmoqda"
        case .micConnecting: return "Mikrofon ulanmoqda"
        case .muted: return "Mikrofon o'chiq"
        case .listening: return "Eshityapman"
        case .thinking: return "Claude o'ylayapti"
        case .acting: return "Bajaryapman"
        case .speaking: return "Gapiryapman"
        }
    }

    private var detail: String {
        let eye = session.activeSource == .glasses ? "Ko'zoynak" : "iPhone"
        let camera = session.fps > 0 ? "\(eye), \(session.fps) fps" : (session.cameraNote.isEmpty ? "Kamera ochilmoqda" : session.cameraNote)
        return session.micName.isEmpty ? camera : "\(camera) | \(session.micName)"
    }

    private var voiceColor: Color {
        switch session.activity {
        case .speaking, .thinking, .acting: return Theme.marigold
        case .listening: return Theme.sky
        default: return Theme.rim
        }
    }

    private var voiceLevel: Double {
        switch session.activity {
        case .speaking, .thinking, .acting: return 0.8
        case .listening: return session.level
        default: return 0
        }
    }
}

/// Tizimning o'z oynasi: kadrlar nusxalanmaydi, shuning uchun 30 fps silliq ko'rinadi.
private struct PhonePreview: UIViewRepresentable {
    let session: AVCaptureSession

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        if let layer = view.layer as? AVCaptureVideoPreviewLayer {
            layer.session = session
            layer.videoGravity = .resizeAspectFill
        }
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {}
}

struct TranscriptSheet: View {
    let lines: [TranscriptLine]

    var body: some View {
        ScrollView {
            TranscriptList(lines: lines).padding(20)
        }
        .defaultScrollAnchor(.bottom)
        .background(Theme.ink)
        .foregroundStyle(Theme.mist)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

struct TranscriptList: View {
    let lines: [TranscriptLine]

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 18) {
            ForEach(lines) { line in
                VStack(alignment: .leading, spacing: 4) {
                    Text(line.speaker).font(.footnote.weight(.semibold))
                        .foregroundStyle(line.role == .user ? Theme.sky : Theme.marigold)
                    Text(line.text).textSelection(.enabled)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
