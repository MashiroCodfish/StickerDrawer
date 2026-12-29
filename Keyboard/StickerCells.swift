import UIKit

// 先给可见位置显示清晰的单帧，再按顺序解码动画，避免滑动时等候整套 GIF。
actor ArtworkDecoder {
    static let posters = ArtworkDecoder()
    static let motion = ArtworkDecoder()

    func image(_ url: URL, pixels: Int, animated: Bool) -> UIImage? {
        guard !Task.isCancelled else { return nil }
        return autoreleasepool {
            StickerPreview.image(at: url, side: pixels, animate: animated, limit: 16)
        }
    }
}

final class StickerPicture: UIImageView {
    private(set) var item: StickerItem?
    private var work: Task<Void, Never>?
    private var wantsMotion = false
    private static let posters: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 5 * 1024 * 1024
        return cache
    }()

    init(radius: CGFloat) {
        super.init(frame: .zero)
        contentMode = .scaleAspectFit
        clipsToBounds = true
        layer.cornerRadius = radius
        layer.cornerCurve = .continuous
    }

    required init?(coder: NSCoder) { fatalError("Use init(radius:)") }

    func show(_ sticker: StickerItem, in folder: URL, pixels: Int, animate: Bool) {
        work?.cancel()
        item = sticker
        let key = "\(sticker.file)-\(pixels)" as NSString
        image = Self.posters.object(forKey: key)
        let source = sticker.url(in: folder)
        let needsPoster = image == nil
        wantsMotion = animate && sticker.isAnimated && !UIAccessibility.isReduceMotionEnabled
        guard needsPoster || wantsMotion else { return }
        work = Task { [weak self] in
            if needsPoster {
                let poster = await ArtworkDecoder.posters.image(source, pixels: pixels, animated: false)
                guard !Task.isCancelled else { return }
                if let poster {
                    Self.posters.setObject(poster, forKey: key, cost: pixels * pixels * 4)
                    self?.image = poster
                } else {
                    self?.image = UIImage(systemName: "exclamationmark.triangle")
                }
            }
            if self?.wantsMotion == true {
                let side = min(pixels, 144)
                let gif = await ArtworkDecoder.motion.image(source, pixels: side, animated: true)
                guard !Task.isCancelled, let gif else { return }
                self?.image = gif
            }
        }
    }

    func clear() {
        work?.cancel()
        work = nil
        image = nil
        item = nil
    }

    func stopMotion() {
        // 若第一帧还没到，保留它的加载任务，但不再继续解码动画。
        wantsMotion = false
        guard let image else { return }
        work?.cancel()
        work = nil
        if let poster = image.images?.first {
            // UIKit 可能判定动图和它的第一帧相等，直接赋值会让旧帧继续留在内存里。
            self.image = nil
            self.image = poster
        }
    }

    static func clearCache() { posters.removeAllObjects() }
    deinit { work?.cancel() }
}

final class GridStickerCell: UICollectionViewCell {
    let picture = StickerPicture(radius: 3)

    override init(frame: CGRect) {
        super.init(frame: frame)
        picture.isUserInteractionEnabled = true
        contentView.addSubview(picture)
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let side = contentView.bounds.height - 2
        picture.frame = CGRect(x: (contentView.bounds.width - side) / 2, y: 1, width: side, height: side)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        picture.clear()
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }
}

final class PackCoverCell: UICollectionViewCell {
    private static let captionHeight: CGFloat = 13
    private static let captionGap: CGFloat = 1
    private let art = StickerPicture(radius: 2)
    private let caption = UILabel()
    private var symbol = false
    private var expansion: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        caption.font = .systemFont(ofSize: 10, weight: .medium)
        caption.textAlignment = .center
        caption.lineBreakMode = .byTruncatingTail
        caption.textColor = .label
        contentView.addSubview(art)
        contentView.addSubview(caption)
        isAccessibilityElement = true
    }

    static func iconFrame(in frame: CGRect, expansion: CGFloat) -> CGRect {
        // 收起时只居中封面，展开时将包名一起居中，整体略向下偏半点。
        let side: CGFloat = 50
        let height = side + (captionGap + captionHeight) * expansion
        return CGRect(x: frame.midX - side / 2, y: frame.midY - height / 2 + 0.5,
                      width: side, height: side)
    }

    func setExpansion(_ fraction: CGFloat) {
        expansion = fraction
        caption.alpha = max(0, 2 * fraction - 1)
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let icon = Self.iconFrame(in: contentView.bounds, expansion: expansion)
        let pad: CGFloat = symbol ? 9 : 2
        art.frame = icon.insetBy(dx: pad, dy: pad)
        caption.frame = CGRect(x: 2, y: icon.maxY + Self.captionGap,
                               width: bounds.width - 4, height: Self.captionHeight)
    }

    func show(_ pack: StickerPack, folder: URL, active: Bool) {
        accessibilityLabel = pack.title
        caption.text = pack.title
        symbol = pack.id == "recent" || pack.isFavorites
        if symbol {
            art.clear()
            art.image = UIImage(systemName: pack.id == "recent" ? "clock" : "bookmark")
        } else if let first = pack.stickers.first {
            art.show(first, in: folder, pixels: 120, animate: false)
        }
        select(active, animated: false)
        setNeedsLayout()
    }

    func select(_ active: Bool, animated: Bool) {
        accessibilityTraits = active ? [.button, .selected] : .button
        let updates = {
            self.art.tintColor = active ? .label : .secondaryLabel
        }
        if animated { UIView.animate(withDuration: 0.16, animations: updates) }
        else { updates() }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        art.clear()
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }
}

final class PackHeading: UICollectionReusableView {
    let title = UILabel()
    override init(frame: CGRect) {
        super.init(frame: frame)
        title.font = .systemFont(ofSize: 13, weight: .medium)
        title.textAlignment = .center
        title.textColor = .secondaryLabel
        title.lineBreakMode = .byTruncatingTail
        title.accessibilityTraits = .header
        addSubview(title)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        title.frame = bounds.insetBy(dx: 12, dy: 0).offsetBy(dx: 0, dy: 2)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }
}
