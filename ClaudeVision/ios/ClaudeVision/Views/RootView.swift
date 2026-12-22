import SwiftUI

struct RootView: View {
    @EnvironmentObject private var session: SessionModel

    var body: some View {
        ZStack {
            Theme.ink.ignoresSafeArea()
            if session.phase == .idle { HomeView() } else { LiveView() }
        }
        .foregroundStyle(Theme.mist)
        .overlay(alignment: .top) { NoticeBar() }
        #if DEBUG
        .onAppear { if ProcessInfo.processInfo.environment["DEMO"] == "live" { session.loadDemo() } }
        #endif
    }
}

private struct NoticeBar: View {
    @EnvironmentObject private var session: SessionModel

    var body: some View {
        if let text = session.notice {
            HStack(alignment: .top, spacing: 12) {
                Text(text).font(.subheadline.weight(.medium)).frame(maxWidth: .infinity, alignment: .leading)
                Button { session.notice = nil } label: {
                    Image(systemName: "xmark").font(.footnote.bold()).frame(width: 28, height: 28)
                }
                .accessibilityLabel("Xabarni yopish")
            }
            .foregroundStyle(Theme.ink)
            .padding(.leading, 16)
            .padding([.trailing, .vertical], 10)
            .background(Theme.mist, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .padding(.horizontal, 16)
            .padding(.top, 60)
            .task(id: text) {
                try? await Task.sleep(nanoseconds: 9_000_000_000)
                if !Task.isCancelled { session.notice = nil }
            }
        }
    }
}
