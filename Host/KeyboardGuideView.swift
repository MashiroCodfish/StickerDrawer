import SwiftUI
import UniformTypeIdentifiers

struct KeyboardGuideView: View {
    @ObservedObject var status: KeyboardStatusMonitor
    var isSheet = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    @State private var sharing: StickerShare?
    @State private var input = ""
    @FocusState private var typing: Bool
    @State private var hovering = false
    @State private var dropFeedback: DropFeedback = .idle
    @State private var preview: UIImage?

    private enum DropFeedback {
        case idle
        case reading
        case gif(Int)
        case png
        case failed(String?)

        var text: String {
            switch self {
            case .idle: return L10n.string("guide.drop.idle")
            case .reading: return L10n.string("guide.drop.reading")
            case .gif(let count): return L10n.format("guide.drop.gif", count)
            case .png: return L10n.string("guide.drop.png")
            case .failed(let message): return message ?? L10n.string("guide.drop.failed")
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !typing {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        statusCard
                        howToCard
                    }
                }
                .scrollIndicators(.hidden)
                .frame(maxHeight: 330)
            }

            VStack(spacing: 12) {
                if let preview {
                    AnimatedPreview(image: preview).frame(width: 112, height: 112)
                } else {
                    Image(systemName: "square.and.arrow.down")
                        .font(.largeTitle)
                        .foregroundStyle(Color.accentColor)
                }
                Text(hovering ? L10n.string("guide.drop.hover") : dropFeedback.text)
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .frame(minHeight: 140)
            .background(hovering ? Color.accentColor.opacity(0.15) : Color(uiColor: .secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(hovering ? 1 : 0.45),
                              style: StrokeStyle(lineWidth: 2, dash: [8, 6])))
            .contentShape(Rectangle())
            .onDrop(of: [.image], isTargeted: $hovering, perform: receive)

            HStack(spacing: 10) {
                Image(systemName: "keyboard").foregroundStyle(.secondary)
                TextField(L10n.string("guide.input.placeholder"), text: $input)
                    .textContentType(StickerLibrary.trialInput)
                    .focused($typing)
                    .submitLabel(.done)
                    .onSubmit { typing = false }
                if typing {
                    Button(L10n.string("guide.input.hide")) { typing = false }
                }
            }
            .padding(16)
            .background(.background, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .padding(18)
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(L10n.string("guide.title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isSheet {
                ToolbarItem(placement: .confirmationAction) {
                    Button(status.isReady ? L10n.string("common.done") : L10n.string("common.later")) {
                        dismiss()
                    }
                }
            }
        }
        .onAppear {
            StickerLibrary.sharedDefaults?.removeObject(forKey: StickerLibrary.trialShareKey)
            status.refresh()
        }
        .onChange(of: phase) { state in
            if state == .active { status.refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
            status.refresh()
            checkPendingTrialShare()
        }
        .task(id: typing) {
            guard typing else { return }
            while !Task.isCancelled {
                status.refresh()
                checkPendingTrialShare()
                try? await Task.sleep(for: .milliseconds(400))
            }
        }
        .sheet(item: $sharing) { share in
            StickerShareSheet(share: share).presentationDetents([.large])
        }
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            checklistRow(
                done: status.isAdded,
                title: L10n.string("guide.status.added"),
                detail: L10n.string(status.isAdded ? "guide.status.addedDone" : "guide.status.addedPending")
            )
            Divider().padding(.leading, 36)
            checklistRow(
                done: status.fullAccessConfirmed,
                title: L10n.string("guide.status.fullAccess"),
                detail: L10n.string(status.fullAccessConfirmed ? "guide.status.fullAccessDone" : "guide.status.fullAccessPending")
            )
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            } label: {
                Label(L10n.string("guide.openSettings"), systemImage: "gear")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .foregroundStyle(.white)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .padding(.top, 2)

            Text(L10n.string("guide.privacyNote"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .background(.background, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var howToCard: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "hand.draw.fill")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 32, height: 32)
                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.string("guide.howTo.title")).font(.headline)
                Text(L10n.string("guide.howTo.body"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .background(.background, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func checklistRow(done: Bool, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(done ? Color.green : Color.orange)
                .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func checkPendingTrialShare() {
        guard typing,
              let defaults = StickerLibrary.sharedDefaults,
              let file = defaults.string(forKey: StickerLibrary.trialShareKey) else { return }
        defaults.removeObject(forKey: StickerLibrary.trialShareKey)
        guard StickerItem.isImageFile(file) else {
            dropFeedback = .failed(nil)
            return
        }
        Task {
            do {
                let folder = file == StickerItem.example.file ? Bundle.main.bundleURL : try StickerLibrary().folder
                sharing = try await StickerShare(file: folder.appendingPathComponent(file))
            } catch {
                dropFeedback = .failed(error.localizedDescription)
            }
        }
    }

    private func receive(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        preview = nil
        let type: UTType = provider.hasItemConformingToTypeIdentifier(UTType.gif.identifier) ? .gif : .png
        dropFeedback = .reading
        provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, error in
            let source = data.flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }
            let image = source.flatMap { StickerPreview.make($0, side: 144, animate: true) }
            let count = source.map(CGImageSourceGetCount) ?? 0
            DispatchQueue.main.async {
                preview = image
                if image == nil {
                    dropFeedback = .failed(error?.localizedDescription)
                } else {
                    dropFeedback = type == .gif ? .gif(count) : .png
                }
            }
        }
        return true
    }
}
