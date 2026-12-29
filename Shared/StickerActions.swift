import LinkPresentation
import Photos
import UniformTypeIdentifiers
import UIKit

enum StickerAction: Hashable {
    case favorite, unfavorite, copy, share, save, remove

    static func menu(favorite: Bool, sample: Bool = false) -> [Self] {
        if sample { return [.copy, .share, .save] }
        return [favorite ? .unfavorite : .favorite, .copy, .share, .save, .remove]
    }

    var title: String {
        switch self {
        case .favorite: return L10n.string("action.favorite")
        case .unfavorite: return L10n.string("action.unfavorite")
        case .copy: return L10n.string("action.copy")
        case .share: return L10n.string("action.share")
        case .save: return L10n.string("action.save")
        case .remove: return L10n.string("action.remove")
        }
    }

    var confirmation: String? {
        switch self {
        case .favorite: return L10n.string("action.confirm.favorite")
        case .unfavorite: return L10n.string("action.confirm.unfavorite")
        case .copy: return L10n.string("action.confirm.copy")
        case .save: return L10n.string("action.confirm.save")
        case .remove: return L10n.string("action.confirm.remove")
        case .share: return nil
        }
    }

    var icon: String {
        switch self {
        case .favorite: return "bookmark"
        case .unfavorite: return "bookmark.slash"
        case .copy: return "doc.on.doc"
        case .share: return "square.and.arrow.up"
        case .save: return "square.and.arrow.down"
        case .remove: return "trash"
        }
    }
}

/// 各项操作使用同一份完整图片，动图不经过 UIImage 或缩略图。
struct StickerPayload {
    let data: Data
    let type: UTType

    init(data: Data, animated: Bool) {
        self.data = data
        type = animated ? .gif : .png
    }

    init(_ item: StickerItem, in folder: URL) throws {
        self.init(data: try Data(contentsOf: item.url(in: folder)), animated: item.isAnimated)
    }

    @MainActor func copyToClipboard() {
        UIPasteboard.general.setData(data, forPasteboardType: type.identifier)
    }

    func saveToPhotos() async throws {
        let authorization = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard authorization == .authorized || authorization == .limited else {
            throw PhotoAccessDenied()
        }
        try await PHPhotoLibrary.shared().performChanges {
            let options = PHAssetResourceCreationOptions()
            options.uniformTypeIdentifier = type.identifier
            PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: options)
        }
    }

    private struct PhotoAccessDenied: LocalizedError {
        var errorDescription: String? { L10n.string("error.photoAccessDenied") }
    }
}

/// 在展示系统面板前准备好单帧封面。分享时仍提供完整的原文件。
struct StickerShare: Identifiable {
    let payload: StickerPayload
    let preview: UIImage?
    let id = UUID()

    init(_ payload: StickerPayload) async {
        self.payload = payload
        let source = CGImageSourceCreateWithData(payload.data as CFData, nil)
        preview = source.flatMap { StickerPreview.make($0, side: 192, animate: false) }
    }

    init(file: URL) async throws {
        try await self.init(StickerPayload(data: Data(contentsOf: file), animated: file.pathExtension == "gif"))
    }

    @MainActor func shareController() -> UIActivityViewController {
        let type = payload.type
        let provider = NSItemProvider()
        provider.suggestedName = L10n.string(type == .gif ? "share.file.gif" : "share.file.png")
        provider.registerDataRepresentation(for: type, visibility: .all) { complete in
            complete(payload.data, nil)
            return nil
        }
        let configuration = UIActivityItemsConfiguration(itemProviders: [provider])
        let info = LPLinkMetadata()
        info.title = L10n.string(type == .gif ? "share.title.gif" : "share.title.png")
        if let preview {
            let thumbnail = NSItemProvider(object: preview)
            info.iconProvider = thumbnail
            info.imageProvider = thumbnail
            configuration.previewProvider = { _, _, _ in thumbnail }
        }
        configuration.metadataProvider = { key in
            if key == .linkPresentationMetadata { return info }
            if key == .title { return info.title }
            return nil
        }
        return UIActivityViewController(activityItemsConfiguration: configuration)
    }
}
