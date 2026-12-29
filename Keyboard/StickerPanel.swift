import UIKit

// Inspired by the pack navigation in Shiiru, Copyright 2026 Alan Ye, GPL-2.0-or-later.
// Modified 2026-12-29 for custom scrolling, drag and drop, and local favorites.
final class StickerPanel: UIView, UICollectionViewDataSource, UICollectionViewDelegate, UIDragInteractionDelegate {
    static let height: CGFloat = 302
    private static let compactSize = CGSize(width: 36, height: 46)
    private static let expandedSize = CGSize(width: 62, height: 80)
    private static let headerHeight: CGFloat = 31
    private let stripViewport = UIView()
    private let gridViewport = UIView()
    private let gridClip = UIView()
    let globe = UIButton(type: .system)
    private let stripLayout = UICollectionViewFlowLayout()
    private let gridLayout = UICollectionViewFlowLayout()
    private lazy var strip = UICollectionView(frame: .zero, collectionViewLayout: stripLayout)
    private lazy var grid = UICollectionView(frame: .zero, collectionViewLayout: gridLayout)
    private let highlight = UIView()
    private let separator = UIView()
    private let message = UILabel()
    private let defaults = UserDefaults.standard
    private var sourcePacks: [StickerPack] = []
    private var preferences = StickerPreferences()
    private var imported: [StickerItem] { sourcePacks.first(where: \.isFavorites)?.stickers ?? [] }
    private var packs: [StickerPack] = []
    private var folder: URL!
    private var selected = -1
    private var expansion: CGFloat = 0
    private var zoomStart: CGFloat = 0
    private var zoomTarget: CGFloat = 0
    private var zoomAnchor: CGFloat = 0
    private var zoomRemainder: CGFloat = 0
    private var zoomTime: CFTimeInterval = 0
    private var zoomLink: CADisplayLink?
    private var hiddenHeight: CGFloat = 0
    private var lastScrollY: CGFloat?
    private var collapseTask: Task<Void, Never>?
    private var headerY: [CGFloat] = []
    private var pendingJump: Int?
    private var resumeY: CGFloat = 0
    private var jumping = false
    private var jumpLink: CADisplayLink?
    private var jumpTime: CFTimeInterval = 0
    private var jumpStart: CGFloat = 0
    private var jumpTarget: CGFloat = 0
    private var jumpTravel: CGFloat = 0
    private var jumpSnapshot: UIView?
    private var jumpScrollY: CGFloat?
    private var resizing = false
    private let scrollBar = StickerScrollBar()
    private let notice = StickerGlassLabel(lines: 3)
    private var noticeTask: Task<Void, Never>?
    var share: ((StickerItem, URL) async throws -> Void)?
    private let header = UICollectionView.elementKindSectionHeader

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        globe.isHidden = true
        globe.setImage(UIImage(systemName: "globe"), for: .normal)
        globe.tintColor = .label
        globe.accessibilityLabel = L10n.string("keyboard.globe")
        stripLayout.scrollDirection = .horizontal
        // 封面一直用同一套布局。展开时只缩放可视区域，不在滚动中换行或重排。
        stripLayout.itemSize = Self.expandedSize
        stripLayout.sectionInset = UIEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        stripLayout.minimumLineSpacing = 0
        stripLayout.minimumInteritemSpacing = 0
        strip.register(PackCoverCell.self, forCellWithReuseIdentifier: "cover")
        strip.accessibilityIdentifier = "StickerPacks"
        strip.showsHorizontalScrollIndicator = false
        strip.alwaysBounceHorizontal = true
        strip.delaysContentTouches = false
        stripViewport.clipsToBounds = true
        gridViewport.clipsToBounds = true
        gridClip.clipsToBounds = true
        addSubview(gridViewport)
        gridViewport.addSubview(gridClip)
        gridClip.addSubview(grid)
        addSubview(stripViewport)
        stripViewport.addSubview(strip)
        highlight.backgroundColor = UIColor.label.withAlphaComponent(0.115)
        highlight.layer.cornerRadius = 9
        highlight.layer.cornerCurve = .continuous
        highlight.isUserInteractionEnabled = false
        highlight.layer.zPosition = -1
        strip.addSubview(highlight)
        gridLayout.sectionInset = UIEdgeInsets(top: 0, left: 4, bottom: 9, right: 16)
        gridLayout.minimumInteritemSpacing = 0
        gridLayout.minimumLineSpacing = 0
        gridLayout.headerReferenceSize = CGSize(width: 1, height: Self.headerHeight)
        grid.register(GridStickerCell.self, forCellWithReuseIdentifier: "sticker")
        grid.register(PackHeading.self, forSupplementaryViewOfKind: header, withReuseIdentifier: "title")
        grid.accessibilityIdentifier = "StickerGrid"
        // 键盘扩展里，没有绘制内容的透明区域可能收不到真实触摸。
        // 让空白处也有图层内容，滚动仍由 UICollectionView 处理。
        let clearImage = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).image { _ in }
        grid.contentInset.top = Self.compactSize.height
        grid.alwaysBounceVertical = true
        grid.allowsSelection = false
        for view in [strip, grid] {
            let background = UIImageView(image: clearImage)
            background.layer.zPosition = -2
            background.isUserInteractionEnabled = true
            view.backgroundView = background
            view.backgroundColor = .clear
            view.dataSource = self
            view.delegate = self
            view.contentInsetAdjustmentBehavior = .never
            view.showsVerticalScrollIndicator = false
            view.scrollsToTop = false
            if #available(iOS 26.0, *) {
                // 顶栏和贴纸网格互不重叠，不需要系统在两者的边缘加模糊蒙层。
                view.topEdgeEffect.isHidden = true
                view.bottomEdgeEffect.isHidden = true
                view.leftEdgeEffect.isHidden = true
                view.rightEdgeEffect.isHidden = true
            }
        }
        separator.isUserInteractionEnabled = false
        separator.backgroundColor = .separator
        message.numberOfLines = 0
        message.textAlignment = .center
        message.font = .preferredFont(forTextStyle: .body)
        message.textColor = .secondaryLabel
        message.isHidden = true
        addSubview(globe)
        addSubview(separator)
        addSubview(message)
        scrollBar.begin = { [weak self] in
            guard let self else { return }
            self.stopJump()
            self.lastScrollY = nil
            self.setExpanded(false)
            self.grid.setContentOffset(self.grid.contentOffset, animated: false)
            self.updateScrollBar()
        }
        scrollBar.move = { [weak self] y in
            guard let self else { return }
            if self.jumping { self.stopJump() }
            self.grid.setContentOffset(CGPoint(x: 0, y: y - self.grid.contentInset.top), animated: false)
        }
        scrollBar.end = { [weak self] in
            guard let self else { return }
            self.snapBar()
            self.updateScrollBar()
            for case let cell as GridStickerCell in self.grid.visibleCells {
                if let item = cell.picture.item, item.isAnimated {
                    self.render(item, on: cell)
                }
            }
        }
        addSubview(scrollBar)
        notice.isHidden = true
        addSubview(notice)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { stopJump() }
    }

    private func updateLayout(for newFrame: CGRect) {
        let resized = grid.bounds.size != newFrame.size
        guard resized || pendingJump != nil else {
            grid.frame.origin = newFrame.origin
            return
        }
        stopJump()
        resizing = true
        let previousY = relativeOffset
        grid.frame = newFrame
        let insets = gridLayout.sectionInset
        let available = newFrame.width - insets.left - insets.right
        let columns = max(5, Int(available / 85))
        let width = floor(available / CGFloat(columns))
        let side = min(70, width - 6)
        gridLayout.itemSize = CGSize(width: width, height: side + 2)
        gridLayout.invalidateLayout()
        grid.layoutIfNeeded()
        // 用实际分区标题的位置定位，不依赖快速滚动时还没完成复用的可见单元格。
        headerY = packs.indices.map { section in
            let path = IndexPath(item: 0, section: section)
            return grid.layoutAttributesForSupplementaryElement(ofKind: header, at: path)?.frame.minY ?? 0
        }
        let end = headerY.last ?? 0
        grid.contentInset.bottom = max(0, end + grid.bounds.height - grid.contentInset.top - grid.contentSize.height)
        if let index = pendingJump {
            pendingJump = nil
            strip.layoutIfNeeded()
            jump(to: index, animated: false, relative: resumeY)
            resumeY = 0
        } else if headerY.indices.contains(selected), !jumping {
            grid.contentOffset.y = offset(for: selected, relative: previousY) - grid.contentInset.top
        }
        resizing = false
    }

    private var gridY: CGFloat { grid.contentOffset.y + grid.contentInset.top }
    private var gridLimit: CGFloat {
        max(0, grid.contentSize.height + grid.contentInset.top + grid.contentInset.bottom - grid.bounds.height)
    }

    private var relativeOffset: CGFloat {
        guard headerY.indices.contains(selected) else { return 0 }
        return max(0, gridY - headerY[selected])
    }

    private func offset(for index: Int, relative: CGFloat) -> CGFloat {
        let limit = gridLimit
        let end = index + 1 < headerY.count ? headerY[index + 1] - Self.headerHeight - 1 : limit
        return max(0, min(headerY[index] + relative, end, limit))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 40, bounds.height > 80 else { return }
        layoutBar()
        updateLayout(for: bounds)
        message.frame = bounds.insetBy(dx: 24, dy: 8)
        if !notice.isHidden { positionNotice() }
        updateScrollBar()
    }

    private func layoutBar() {
        let compact = Self.compactSize
        let large = Self.expandedSize
        let barHeight = compact.height + (large.height - compact.height) * expansion
        let left: CGFloat = globe.isHidden ? 0 : 44
        globe.frame = CGRect(x: 0, y: (barHeight - 44) / 2 - hiddenHeight, width: 44, height: 44)
        stripViewport.frame = CGRect(x: left, y: -hiddenHeight, width: bounds.width - left, height: barHeight)
        let scale = (compact.width + (large.width - compact.width) * expansion) / large.width
        let width = stripViewport.bounds.width / scale
        if strip.bounds.width != width || strip.bounds.height != large.height {
            let previousScale = strip.transform.a
            var rect = CGRect(x: strip.bounds.minX, y: 0, width: width, height: large.height)
            if previousScale != scale {
                // 缩放前后，锚点下的封面保持在同一个屏幕位置。
                rect.origin.x += zoomRemainder + zoomAnchor * (1 / previousScale - 1 / scale)
                let maxX = max(0, strip.contentSize.width - width)
                rect.origin.x = min(maxX, max(0, rect.origin.x))
            }
            strip.bounds = rect
            // 保留滚动视图对齐像素时舍掉的小数，避免逐帧累积偏移。
            zoomRemainder = rect.origin.x - strip.bounds.minX
            strip.transform = CGAffineTransform(scaleX: scale, y: scale)
            strip.center = CGPoint(x: stripViewport.bounds.midX, y: large.height * scale / 2)
            positionHighlight()
        }
        layoutVisibleArea()
    }

    private func layoutVisibleArea() {
        // 固定网格和键盘的尺寸，只移动裁剪边界，避免改变列表位置和惯性。
        let top = stripViewport.frame.maxY
        let line = 1 / max(traitCollection.displayScale, 1)
        separator.frame = CGRect(x: 0, y: top - line, width: bounds.width, height: line)
        gridViewport.frame = CGRect(x: 0, y: top, width: bounds.width, height: max(0, bounds.height - top))
        gridViewport.bounds.origin.y = top
        if jumpSnapshot == nil {
            gridClip.transform = .identity
            gridClip.bounds = bounds
            gridClip.center = CGPoint(x: bounds.midX, y: bounds.midY)
        }
        scrollBar.frame = CGRect(x: bounds.width - 44, y: top, width: 44, height: gridViewport.bounds.height)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let target = super.hitTest(point, with: event)
        // 滚动条覆盖的区域里，按到贴纸就让它处理拖放和长按，空白处仍可快速滚动。
        if target === scrollBar, let picture = grid.hitTest(convert(point, to: grid), with: event) as? StickerPicture {
            return picture
        }
        return target
    }

    private func updateScrollBar() {
        guard packs.indices.contains(selected) else { scrollBar.isHidden = true; return }
        let page = grid.bounds.height - grid.contentInset.top
        scrollBar.update(offset: jumpScrollY ?? gridY, contentHeight: gridLimit + page,
                         pageHeight: page, pack: packs[selected].title)
    }

    func display(_ enabled: [StickerPack], folder: URL, preferences: StickerPreferences = StickerPreferences()) {
        scrollBar.finish()
        globe.accessibilityLabel = L10n.string("keyboard.globe")
        scrollBar.accessibilityLabel = L10n.string("keyboard.scrollbar")
        self.folder = folder
        self.preferences = preferences
        sourcePacks = enabled
        let regular = preferences.visiblePacks(enabled).filter { !$0.stickers.isEmpty }
        let saved = preferences.merged(with: imported)
        guard !regular.isEmpty || !saved.isEmpty else {
            let empty = preferences.removedItems.isEmpty
            showMessage(L10n.string(empty ? "keyboard.empty.noneEnabled" : "keyboard.empty.allRemoved"))
            return
        }
        message.isHidden = true
        for view in [stripViewport, separator, gridViewport] { view.isHidden = false }
        var sections: [StickerPack] = []
        if !saved.isEmpty {
            sections.append(StickerPack(id: StickerPack.favoritesID, title: L10n.string("packs.favorites"), stickers: saved))
        }
        if let recent = defaults.stringArray(forKey: "recent"), !recent.isEmpty {
            let lookup = Dictionary((saved + regular.flatMap(\.stickers)).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let items = recent.compactMap { lookup[$0] }
            if !items.isEmpty { sections.append(StickerPack(id: "recent", title: L10n.string("packs.recent"), stickers: items)) }
        }
        let previous = defaults.string(forKey: "selectedPack")
        resumeY = packs.indices.contains(selected) && packs[selected].id == previous ? relativeOffset : 0
        packs = sections + regular
        selected = -1
        stopJump()
        pendingJump = packs.firstIndex { $0.id == previous } ?? 0
        strip.reloadData()
        grid.reloadData()
        setNeedsLayout()
    }

    func showMessage(_ text: String) {
        stopJump()
        scrollBar.finish()
        scrollBar.isHidden = true
        sourcePacks = []
        preferences = StickerPreferences()
        packs = []
        selected = -1
        pendingJump = nil
        headerY = []
        strip.reloadData()
        grid.reloadData()
        stripViewport.isHidden = true
        separator.isHidden = true
        gridViewport.isHidden = true
        message.text = text
        message.isHidden = false
    }

    func suspend() {
        stopJump()
        lastScrollY = nil
        hiddenHeight = 0
        noticeTask?.cancel()
        notice.isHidden = true
        scrollBar.finish()
        setExpanded(false, animate: false)
        for case let cell as GridStickerCell in grid.visibleCells { cell.picture.clear() }
    }

    func releaseCachedImages() {
        StickerPicture.clearCache()
        for case let cell as GridStickerCell in grid.visibleCells {
            cell.picture.stopMotion()
        }
    }

    private func setExpanded(_ value: Bool, animate: Bool = true) {
        collapseTask?.cancel()
        let target: CGFloat = value ? 1 : 0
        guard zoomTarget != target || !animate else { return }
        zoomLink?.invalidate()
        zoomLink = nil
        zoomTarget = target
        zoomRemainder = 0
        guard animate, !UIAccessibility.isReduceMotionEnabled, target != expansion else {
            expansion = target
            for case let cover as PackCoverCell in strip.visibleCells { cover.setExpansion(expansion) }
            setNeedsLayout()
            return
        }
        let width = stripViewport.bounds.width
        if value {
            zoomAnchor = strip.panGestureRecognizer.location(in: stripViewport).x
        } else if strip.bounds.minX <= 0 {
            zoomAnchor = 0
        } else if strip.bounds.maxX >= strip.contentSize.width - 1 {
            zoomAnchor = width
        } else {
            zoomAnchor = width / 2
        }
        zoomStart = expansion
        zoomTime = CACurrentMediaTime()
        let link = CADisplayLink(target: self, selector: #selector(advanceZoom(_:)))
        zoomLink = link
        link.add(to: .main, forMode: .common)
    }

    @objc private func advanceZoom(_ link: CADisplayLink) {
        let t = min(1, max(0, (link.targetTimestamp - zoomTime) / 0.26))
        expansion = zoomStart + (zoomTarget - zoomStart) * (1 - pow(1 - t, 3))
        if t == 1 {
            link.invalidate()
            zoomLink = nil
        }
        UIView.performWithoutAnimation {
            layoutBar()
            strip.layoutIfNeeded()
            for case let cover as PackCoverCell in strip.visibleCells {
                cover.setExpansion(expansion)
            }
            updateScrollBar()
        }
    }

    private func scheduleCollapse() {
        collapseTask?.cancel()
        collapseTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 800_000_000) } catch { return }
            guard let self else { return }
            if self.strip.isTracking || self.strip.isDecelerating {
                self.scheduleCollapse()
            } else {
                self.setExpanded(false)
            }
        }
    }

    private func positionHighlight() {
        guard packs.indices.contains(selected) else { return }
        let size = stripLayout.itemSize
        let frame = CGRect(origin: CGPoint(x: stripLayout.sectionInset.left + CGFloat(selected) * size.width, y: 0), size: size)
        highlight.frame = PackCoverCell.iconFrame(in: frame, expansion: expansion)
    }

    private func select(_ index: Int, animated: Bool) {
        guard packs.indices.contains(index) else { return }
        selected = index
        let animated = animated && !UIAccessibility.isReduceMotionEnabled
        if animated {
            UIView.animate(withDuration: 0.24, delay: 0,
                           options: [.allowUserInteraction, .beginFromCurrentState, .curveEaseOut]) {
                self.positionHighlight()
            }
        } else { positionHighlight() }
        if packs[index].id != "example" { defaults.set(packs[index].id, forKey: "selectedPack") }
        for case let cell as PackCoverCell in strip.visibleCells {
            cell.select(strip.indexPath(for: cell)?.item == index, animated: animated)
        }
        guard !strip.isTracking, !strip.isDecelerating, zoomLink == nil else { return }
        let width = stripLayout.itemSize.width
        let center = stripLayout.sectionInset.left + (CGFloat(index) + 0.5) * width
        let viewport = strip.bounds.width
        if center < strip.contentOffset.x + width || center > strip.contentOffset.x + viewport - width {
            let limit = max(0, strip.contentSize.width - viewport)
            let x = min(limit, max(0, center - viewport / 2))
            strip.setContentOffset(CGPoint(x: x, y: 0), animated: animated)
        }
    }

    private func stopJump() {
        jumpLink?.invalidate()
        jumpLink = nil
        jumpSnapshot?.removeFromSuperview()
        jumpSnapshot = nil
        jumpScrollY = nil
        jumping = false
        gridClip.transform = .identity
        gridClip.bounds = bounds
        gridClip.center = CGPoint(x: bounds.midX, y: bounds.midY)
    }

    private func jump(to index: Int, animated: Bool, relative: CGFloat = 0) {
        guard headerY.indices.contains(index) else { return }
        let insetTop = grid.contentInset.top
        let targetY = offset(for: index, relative: relative)
        let target = targetY - insetTop
        if jumping && abs(targetY - jumpTarget) <= 1 { return }

        let page = max(0, bounds.height - insetTop)
        let currentY = jumpScrollY ?? gridY
        let distance = abs(targetY - currentY)
        let animate = animated && distance > 1 && page > 0 && window != nil && !UIAccessibility.isReduceMotionEnabled
        let wasSliding = jumpSnapshot != nil
        let previousGridY = gridY

        // 超过一屏时先截取当前可见画面，再直接切到目标包做同方向衔接滑动，
        // 这样近距和远距都有一致的弹簧过渡，也不会在途经几十个贴纸包时闪烁或卡顿。
        let slideSnapshot: UIView?
        let slideRect: CGRect
        if animate, wasSliding || distance > page {
            if wasSliding {
                slideRect = gridViewport.bounds
                slideSnapshot = gridViewport.resizableSnapshotView(from: slideRect, afterScreenUpdates: false, withCapInsets: .zero)
            } else {
                slideRect = CGRect(x: 0, y: insetTop, width: bounds.width, height: page)
                slideSnapshot = gridClip.resizableSnapshotView(from: slideRect, afterScreenUpdates: false, withCapInsets: .zero)
            }
        } else {
            slideSnapshot = nil
            slideRect = .zero
        }

        stopJump()
        select(index, animated: animated)
        jumping = true
        grid.setContentOffset(grid.contentOffset, animated: false)

        guard animate else {
            grid.setContentOffset(CGPoint(x: 0, y: target), animated: false)
            jumping = false
            updateScrollBar()
            return
        }

        jumpStart = currentY
        jumpTarget = targetY
        jumpTime = CACurrentMediaTime()

        if let snapshot = slideSnapshot {
            let referenceY = wasSliding ? previousGridY : currentY
            let direction: CGFloat = targetY >= referenceY ? 1 : -1
            jumpTravel = direction * page
            jumpScrollY = currentY
            snapshot.isUserInteractionEnabled = false
            snapshot.bounds = CGRect(origin: .zero, size: slideRect.size)
            snapshot.center = CGPoint(x: slideRect.midX, y: slideRect.midY)
            gridViewport.addSubview(snapshot)
            jumpSnapshot = snapshot

            gridClip.bounds = CGRect(x: 0, y: insetTop, width: bounds.width, height: page)
            gridClip.center = CGPoint(x: bounds.midX, y: insetTop + page / 2)
            gridClip.transform = CGAffineTransform(translationX: 0, y: jumpTravel)
            grid.setContentOffset(CGPoint(x: 0, y: target), animated: false)
            grid.layoutIfNeeded()
        } else {
            jumpTravel = 0
        }

        let link = CADisplayLink(target: self, selector: #selector(advanceJump(_:)))
        jumpLink = link
        link.add(to: .main, forMode: .common)
        updateScrollBar()
    }

    @objc private func advanceJump(_ link: CADisplayLink) {
        let t = min(1, max(0, (link.targetTimestamp - jumpTime) / 0.38))
        let k = 7.0
        let progress = t == 1 ? 1 : (1 - (1 + k * t) * exp(-k * t)) / (1 - (1 + k) * exp(-k))
        let y = jumpStart + (jumpTarget - jumpStart) * progress
        if let snapshot = jumpSnapshot {
            snapshot.transform = CGAffineTransform(translationX: 0, y: -jumpTravel * progress)
            gridClip.transform = CGAffineTransform(translationX: 0, y: jumpTravel * (1 - progress))
            jumpScrollY = y
            updateScrollBar()
        } else {
            grid.contentOffset.y = y - grid.contentInset.top
        }
        if t == 1 {
            stopJump()
            updateScrollBar()
        }
    }

    private func setHiddenHeight(_ amount: CGFloat) {
        guard amount != hiddenHeight else { return }
        hiddenHeight = amount
        stripViewport.frame.origin.y = -amount
        globe.frame.origin.y = (stripViewport.bounds.height - 44) / 2 - amount
        layoutVisibleArea()
    }

    private func finishGridScroll() {
        guard lastScrollY != nil else { return }
        lastScrollY = nil
        snapBar()
    }

    private func snapBar() {
        let height = Self.compactSize.height
        let room = min(gridY, gridLimit - gridY)
        let target: CGFloat = hiddenHeight >= height / 2 && room >= height ? height : 0
        guard hiddenHeight != target else { return }
        UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.18,
                       delay: 0, options: [.allowUserInteraction, .curveEaseOut, .beginFromCurrentState]) {
            self.setHiddenHeight(target)
            self.updateScrollBar()
        }
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        scrollBar.stopMomentum()
        if scrollView === strip {
            lastScrollY = nil
            // 横滑打断列表惯性时，保留两端尚未结束的回弹。
            if !jumping, (0...gridLimit).contains(gridY) {
                grid.setContentOffset(grid.contentOffset, animated: false)
            }
            setHiddenHeight(0)
            updateScrollBar()
            setExpanded(true)
        } else {
            stopJump()
            setExpanded(false)
            lastScrollY = min(gridLimit, max(0, gridY))
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === grid, !resizing, pendingJump == nil, !packs.isEmpty else { return }
        defer { updateScrollBar() }
        guard !jumping else { return }
        if let previous = lastScrollY {
            // 只累计手势和惯性产生的有效位移，忽略两端的弹性回弹。
            let current = min(gridLimit, max(0, gridY))
            lastScrollY = current
            let room = min(current, gridLimit - current)
            setHiddenHeight(min(Self.compactSize.height, room, max(0, hiddenHeight + current - previous)))
        }
        let top = gridY - (scrollBar.scrubbing ? 0 : hiddenHeight) + Self.headerHeight
        if let index = headerY.lastIndex(where: { $0 <= top }), index != selected {
            select(index, animated: !scrollBar.scrubbing && hiddenHeight < Self.compactSize.height)
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        if scrollView === strip { scheduleCollapse() }
        else { finishGridScroll() }
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate: Bool) {
        guard !willDecelerate else { return }
        if scrollView === strip { scheduleCollapse() }
        else { finishGridScroll() }
    }

    func numberOfSections(in cv: UICollectionView) -> Int { cv === strip ? 1 : packs.count }

    func collectionView(_ cv: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        cv === strip ? packs.count : packs[section].stickers.count
    }

    func collectionView(_ cv: UICollectionView, viewForSupplementaryElementOfKind kind: String,
                        at path: IndexPath) -> UICollectionReusableView {
        let heading = cv.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: "title", for: path) as! PackHeading
        heading.title.text = packs[path.section].title
        return heading
    }

    func collectionView(_ cv: UICollectionView, cellForItemAt path: IndexPath) -> UICollectionViewCell {
        if cv === strip {
            let cell = cv.dequeueReusableCell(withReuseIdentifier: "cover", for: path) as! PackCoverCell
            cell.show(packs[path.item], folder: folder, active: selected == path.item)
            return cell
        }
        let cell = cv.dequeueReusableCell(withReuseIdentifier: "sticker", for: path) as! GridStickerCell
        let pack = packs[path.section]
        let item = pack.stickers[path.item]
        cell.accessibilityLabel = item.emoji.isEmpty ? pack.title : item.emoji
        cell.accessibilityHint = L10n.string("keyboard.cellHint")
        installInteractions(on: cell.picture)
        return cell
    }

    func collectionView(_ cv: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt path: IndexPath) {
        if let tile = cell as? GridStickerCell {
            let sticker = packs[path.section].stickers[path.item]
            render(sticker, on: tile)
        } else if let cover = cell as? PackCoverCell {
            cover.setExpansion(expansion)
            cover.select(selected == path.item, animated: false)
        }
    }

    private func render(_ item: StickerItem, on cell: GridStickerCell) {
        let pixels = Int(gridLayout.itemSize.height * traitCollection.displayScale)
        cell.picture.show(item, in: folder, pixels: pixels, animate: !scrollBar.scrubbing)
    }

    func collectionView(_ cv: UICollectionView, didEndDisplaying cell: UICollectionViewCell, forItemAt path: IndexPath) {
        (cell as? GridStickerCell)?.picture.clear()
    }

    func collectionView(_ cv: UICollectionView, didSelectItemAt path: IndexPath) {
        guard cv === strip else { return }
        scrollBar.stopMomentum()
        cv.deselectItem(at: path, animated: false)
        lastScrollY = nil
        setHiddenHeight(0)
        setExpanded(false)
        jump(to: path.item, animated: true)
    }

    private func installInteractions(on image: StickerPicture) {
        guard !image.interactions.contains(where: { $0 is UIDragInteraction }) else { return }
        let drag = UIDragInteraction(delegate: self)
        drag.isEnabled = true
        image.isUserInteractionEnabled = true
        image.addInteraction(drag)
        image.addInteraction(UIContextMenuInteraction(delegate: self))
    }

    func dragInteraction(_ interaction: UIDragInteraction, itemsForBeginning session: UIDragSession) -> [UIDragItem] {
        guard !packs.isEmpty, let picture = interaction.view as? StickerPicture, let item = picture.item else { return [] }
        scrollBar.stopMomentum()
        return [item.dragItem(in: folder)]
    }

    func dragInteraction(_ interaction: UIDragInteraction, sessionDidTransferItems session: UIDragSession) {
        guard let key = session.items.first?.localObject as? String, key != "test" else { return }
        var recent = defaults.stringArray(forKey: "recent") ?? []
        recent.removeAll { $0 == key }
        recent.insert(key, at: 0)
        defaults.set(Array(recent.prefix(32)), forKey: "recent")
        reloadPersonalSections()
    }

    private func reloadPersonalSections() {
        display(sourcePacks, folder: folder, preferences: preferences)
    }

    private func positionNotice() {
        let size = notice.sizeThatFits(CGSize(width: bounds.width - 32, height: bounds.height - 32))
        notice.bounds.size = size
        notice.center = CGPoint(x: bounds.midX, y: bounds.height - 14 - size.height / 2)
    }

    func showNotice(_ text: String, error: Bool = false) {
        noticeTask?.cancel()
        notice.setText(text, symbol: error ? "exclamationmark.circle" : "checkmark")
        positionNotice()
        let motion = !UIAccessibility.isReduceMotionEnabled
        let rest = motion ? CGAffineTransform(translationX: 0, y: 6).scaledBy(x: 0.96, y: 0.96) : .identity
        if notice.isHidden {
            notice.transform = rest
            notice.contentView.alpha = 0
            notice.effect = nil
            notice.isHidden = false
        }
        UIView.animate(withDuration: 0.2, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
            self.notice.effect = self.notice.material
            self.notice.contentView.alpha = 1
            self.notice.transform = .identity
        }
        UIAccessibility.post(notification: .announcement, argument: text)
        noticeTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(error ? 3 : 1.8)) } catch { return }
            guard let self else { return }
            UIView.animate(withDuration: 0.16, animations: {
                self.notice.transform = rest
                self.notice.contentView.alpha = 0
                self.notice.effect = nil
            }) { finished in
                if finished, self.notice.effect == nil { self.notice.isHidden = true }
            }
        }
    }
}

extension StickerPanel: UIContextMenuInteractionDelegate {
    func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard let picture = interaction.view as? StickerPicture, let item = picture.item else { return nil }
        scrollBar.stopMomentum()
        let configuration = UIContextMenuConfiguration(identifier: item.id as NSString, previewProvider: nil) { [weak self] _ in
            self?.actionMenu(for: item)
        }
        configuration.preferredMenuElementOrder = .fixed
        return configuration
    }

    private func actionMenu(for item: StickerItem) -> UIMenu {
        let saved = preferences.merged(with: imported).contains { $0.id == item.id }
        let actions = StickerAction.menu(favorite: saved, sample: item.id == "test")
        func button(_ action: StickerAction) -> UIAction {
            UIAction(title: action.title, image: UIImage(systemName: action.icon),
                     attributes: action == .remove ? .destructive : []) { [weak self] _ in
                Task { await self?.perform(action, item: item) }
            }
        }
        // 常用操作横排显示图标，保存和删除保留文字，避免挤出键盘。
        let quick = actions.filter { $0 != .save && $0 != .remove }
        let row = UIMenu(options: .displayInline, children: quick.map(button))
        row.preferredElementSize = .small
        let labeled = actions.filter { $0 == .save || $0 == .remove }
        return UIMenu(children: [row] + labeled.map(button))
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration,
                                highlightPreviewForItemWithIdentifier identifier: NSCopying) -> UITargetedPreview? {
        guard let picture = interaction.view, let parent = picture.superview else { return nil }
        let params = UIPreviewParameters()
        params.backgroundColor = .clear
        let target = UIPreviewTarget(container: parent, center: picture.center,
                                     transform: CGAffineTransform(scaleX: 1.08, y: 1.08))
        return UITargetedPreview(view: picture, parameters: params, target: target)
    }

    private func perform(_ action: StickerAction, item: StickerItem) async {
        do {
            switch action {
            case .favorite, .unfavorite, .remove:
                var next = try StickerPreferences.load(in: folder)
                if action == .remove { next.remove(item) }
                else { next.toggle(item, telegram: imported) }
                try next.save(in: folder)
                preferences = next
                reloadPersonalSections()
            case .copy:
                try StickerPayload(item, in: folder).copyToClipboard()
            case .share:
                try await share?(item, folder)
            case .save:
                try await StickerPayload(item, in: folder).saveToPhotos()
            }
            if let confirmation = action.confirmation { showNotice(confirmation) }
        } catch { showNotice(error.localizedDescription, error: true) }
    }
}
