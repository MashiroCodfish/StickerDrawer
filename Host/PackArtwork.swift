import SwiftUI
import TDLibKit

enum ArtworkSource: Identifiable {
    case local(StickerItem)
    case cover(StickerSetInfo)
    case remote(Sticker, fullSize: Bool)

    var menuPreview: ArtworkSource {
        if case .remote(let sticker, _) = self { return .remote(sticker, fullSize: true) }
        return self
    }

    var stickerKey: String? {
        switch self {
        case .local(let item): return item.id
        case .remote(let sticker, _): return sticker.key
        case .cover: return nil
        }
    }

    var id: String {
        switch self {
        case .local(let item): return item.file
        case .cover(let set):
            let key = set.thumbnail?.file.remote.uniqueId ?? set.covers.first?.sticker.remote.uniqueId ?? ""
            return "pack-\(set.key)-\(key)"
        case .remote(let item, let full):
            return "sticker-\(item.id.rawValue)-\(full)"
        }
    }
}

@MainActor
final class PackArtwork {
    weak var client: TDLibClient?
    private let cache = NSCache<NSString, UIImage>()

    init() { cache.totalCostLimit = 28 * 1024 * 1024 }

    func clear() {
        cache.removeAllObjects()
        client = nil
    }

    func thumbnail(for source: ArtworkSource, side: Int) -> UIImage? {
        let small: ArtworkSource
        if case .remote(let sticker, _) = source { small = .remote(sticker, fullSize: false) }
        else { small = source }
        return cache.object(forKey: "\(small.id)/\(side)" as NSString)
    }

    func image(for source: ArtworkSource, side: Int) async throws -> UIImage {
        let key = "\(source.id)/\(side)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let owner = client
        let result: UIImage
        switch source {
        case .local(let item):
            let url = item.url(in: try StickerLibrary().folder)
            result = try await Self.localImage(url, side: side)
        case .remote(let sticker, let full):
            if !full, let thumb = sticker.thumbnail {
                result = try await load(thumb.file, format: .stickerFormatWebp, side: side)
            } else {
                result = try await load(sticker.sticker, format: sticker.format, side: side)
            }
        case .cover(let set):
            result = try await cover(for: set, side: side)
        }
        try Task.checkCancellation()
        guard owner === client else { throw CancellationError() }
        let cost = Int(result.size.width * result.size.height) * 4 * (result.images?.count ?? 1)
        cache.setObject(result, forKey: key, cost: cost)
        return result
    }

    private nonisolated static func localImage(_ url: URL, side: Int) async throws -> UIImage {
        try Task.checkCancellation()
        guard let image = StickerPreview.image(at: url, side: side, limit: 18) else { throw ConversionError.decode }
        return image
    }

    private func cover(for info: StickerSetInfo, side: Int) async throws -> UIImage {
        if let thumbnail = info.thumbnail {
            let format: StickerFormat
            switch thumbnail.format {
            case .thumbnailFormatTgs: format = .stickerFormatTgs
            case .thumbnailFormatWebm: format = .stickerFormatWebm
            default: format = .stickerFormatWebp
            }
            do { return try await load(thumbnail.file, format: format, side: side) }
            catch {
                // Telegram 更新封面后，旧缩略图的引用会失效。此时改用包内真实的第一张贴纸。
                try Task.checkCancellation()
            }
        }
        let first: Sticker
        if let sticker = info.covers.first { first = sticker }
        else {
            guard let client, let sticker = try await client.getStickerSet(setId: info.id).stickers.first
            else { throw ConversionError.download }
            first = sticker
        }
        if let thumb = first.thumbnail {
            return try await load(thumb.file, format: .stickerFormatWebp, side: side)
        }
        return try await load(first.sticker, format: first.format, side: side)
    }

    private func load(_ file: TDLibKit.File, format: StickerFormat, side: Int) async throws -> UIImage {
        try Task.checkCancellation()
        guard let client else { throw CancellationError() }
        let result = try await client.downloadFile(
            fileId: file.id, limit: 0, offset: 0, priority: 18, synchronous: true)
        try Task.checkCancellation()
        guard result.local.isDownloadingCompleted else { throw ConversionError.download }
        return try await StickerConverter.preview(at: URL(fileURLWithPath: result.local.path), format: format, side: side)
    }
}

struct StickerArt: View {
    let source: ArtworkSource
    let loader: PackArtwork
    let side: Int
    var previewSide: Int? = nil
    @State private var picture: UIImage?
    @State private var failed = false
    @State private var retry = 0

    var body: some View {
        ZStack {
            if failed {
                Button { retry += 1 } label: {
                    Image(systemName: "arrow.clockwise").padding(10)
                }.buttonStyle(.borderless).accessibilityLabel(L10n.string("packs.a11y.reloadPreview"))
            } else if let picture {
                AnimatedPreview(image: picture).transition(.opacity)
            } else {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(uiColor: .quaternarySystemFill))
                if previewSide != nil { ProgressView() }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .task(id: "\(source.id)/\(retry)") {
            failed = false
            picture = previewSide.flatMap { loader.thumbnail(for: source, side: $0) }
            do {
                let image = try await loader.image(for: source, side: side)
                try Task.checkCancellation()
                withAnimation(.easeOut(duration: 0.15)) { picture = image }
            } catch {
                guard !Task.isCancelled else { return }
                failed = true
            }
        }
        .onDisappear { picture = nil }
    }
}

struct AnimatedPreview: UIViewRepresentable {
    let image: UIImage
    func makeUIView(context: Context) -> UIImageView {
        let view = UIImageView()
        view.contentMode = .scaleAspectFit
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }
    func updateUIView(_ view: UIImageView, context: Context) {
        if view.image !== image { view.image = image }
    }
}
