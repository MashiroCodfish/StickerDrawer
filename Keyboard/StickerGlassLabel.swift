import UIKit

final class StickerGlassLabel: UIVisualEffectView {
    let material: UIVisualEffect
    private let label = UILabel()
    private let icon = UIImageView()

    init(lines: Int = 1) {
        if #available(iOS 26.0, *) {
            material = UIGlassEffect(style: .regular)
        } else {
            material = UIBlurEffect(style: .systemMaterial)
        }
        super.init(effect: material)
        if #available(iOS 26.0, *) {
            cornerConfiguration = .capsule(maximumRadius: 22)
        } else { clipsToBounds = true }
        isUserInteractionEnabled = false
        label.font = UIFontMetrics(forTextStyle: .subheadline)
            .scaledFont(for: .systemFont(ofSize: 15, weight: .semibold))
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .label
        label.numberOfLines = lines
        label.textAlignment = .center
        icon.tintColor = .label
        icon.contentMode = .scaleAspectFit
        icon.preferredSymbolConfiguration = .init(pointSize: 15, weight: .semibold)
        contentView.addSubview(icon)
        contentView.addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError("Use init(lines:)") }

    func setText(_ text: String, symbol: String? = nil) {
        label.text = text
        icon.image = symbol.flatMap { UIImage(systemName: $0) }
        setNeedsLayout()
    }

    private var iconWidth: CGFloat { icon.image == nil ? 0 : 24 }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let padding = 30 + iconWidth
        let text = label.sizeThatFits(CGSize(width: max(1, size.width - padding), height: size.height))
        return CGSize(width: min(size.width, ceil(text.width) + padding),
                      height: min(size.height, ceil(text.height) + (iconWidth == 0 ? 14 : 20)))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if #unavailable(iOS 26.0) { layer.cornerRadius = min(22, bounds.height / 2) }
        icon.frame = CGRect(x: 15, y: bounds.midY - 9, width: 18, height: 18)
        label.frame = CGRect(x: 15 + iconWidth, y: 0, width: bounds.width - 30 - iconWidth, height: bounds.height)
    }
}
