import SwiftUI

struct StickerManagement: View {
    @ObservedObject var telegram: Telegram
    @EnvironmentObject private var languageStore: LanguageStore
    @State private var confirmAll = false
    @State private var failure: String?

    var body: some View {
        let _ = languageStore.language
        let removed = telegram.preferences.removedItems
        Group {
            if removed.isEmpty {
                VStack(spacing: 14) {
                    Image(systemName: "square.stack.3d.up")
                        .font(.system(size: 36, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text(L10n.string("management.empty.title")).font(.headline)
                    Text(L10n.string("management.empty.body"))
                        .foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .padding()
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 78), spacing: 14)], spacing: 20) {
                        ForEach(removed) { item in
                            VStack(spacing: 8) {
                                Color.clear.aspectRatio(1, contentMode: .fit)
                                    .overlay {
                                        StickerArt(source: .local(item), loader: telegram.artwork, side: 192)
                                    }
                                Button(L10n.string("management.restore")) { restore(item.id) }
                                    .font(.subheadline.weight(.medium))
                                    .buttonStyle(.bordered)
                                    .buttonBorderShape(.capsule)
                                    .accessibilityLabel(item.emoji.isEmpty ? L10n.string("management.a11y.restore") : L10n.format("management.a11y.restoreEmoji", item.emoji))
                            }
                        }
                    }
                    .padding(18)
                }
            }
        }
        .navigationTitle(L10n.string("management.title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !removed.isEmpty {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(L10n.string("management.restoreAll")) { confirmAll = true }
                }
            }
        }
        .onAppear { telegram.readPreferences() }
        .confirmationDialog(L10n.string("management.confirm.restoreAll"), isPresented: $confirmAll, titleVisibility: .visible) {
            Button(L10n.string("management.restoreAll")) { restore(nil) }
        }
        .alert(L10n.string("management.error.title"), isPresented: Binding(
            get: { failure != nil }, set: { if !$0 { failure = nil } }
        )) {
            Button(L10n.string("common.ok"), role: .cancel) {}
        } message: { Text(failure ?? "") }
    }

    private func restore(_ id: String?) {
        do { try telegram.restoreSticker(id) }
        catch { failure = error.localizedDescription }
    }
}

struct StickerShareSheet: UIViewControllerRepresentable {
    let share: StickerShare

    func makeUIViewController(context: Context) -> UIActivityViewController {
        share.shareController()
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
