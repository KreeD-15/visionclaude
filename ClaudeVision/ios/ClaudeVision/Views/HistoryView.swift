import SwiftUI

struct HistoryView: View {
    @EnvironmentObject private var history: History
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(history.items) { item in
                    NavigationLink {
                        ScrollView { TranscriptList(lines: item.lines).padding(20) }
                            .background(Theme.ink)
                            .navigationTitle(item.date.formatted(date: .abbreviated, time: .shortened))
                            .navigationBarTitleDisplayMode(.inline)
                            .toolbar { ShareLink(item: item.shareText) }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.title).lineLimit(2)
                            Text(item.date.formatted(date: .abbreviated, time: .shortened))
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                .onDelete(perform: history.remove)
                .listRowBackground(Theme.lens)
            }
            .scrollContentBackground(.hidden)
            .background(Theme.ink)
            .overlay {
                if history.items.isEmpty {
                    ContentUnavailableView(
                        "Suhbatlar yo'q", systemImage: "text.bubble",
                        description: Text("Tugatgan suhbatlaringiz matni shu yerda turadi."))
                }
            }
            .navigationTitle("Suhbatlar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Yopish") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
    }
}
