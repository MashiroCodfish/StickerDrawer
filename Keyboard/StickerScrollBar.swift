import UIKit
import UIKit.UIGestureRecognizerSubclass

/// 手势覆盖整条右边缘，只有贴边的短滑块可见。
final class StickerScrollBar: UIView {
    private let thumb = UIView()
    private lazy var impact: UIImpactFeedbackGenerator = {
        if #available(iOS 17.5, *) { return UIImpactFeedbackGenerator(style: .medium, view: self) }
        return UIImpactFeedbackGenerator(style: .medium)
    }()
    private var startY: CGFloat = 0
    private var startPosition: CGFloat = 0
    private var lastY: CGFloat = 0
    private var lastTime: TimeInterval = 0
    private var motion = ScrollMomentum()
    private var displayLink: CADisplayLink?
    private var travel: CGFloat = 0
    private var limit: CGFloat = 0
    private var pageHeight: CGFloat = 0
    private var offset: CGFloat = 0
    private(set) var scrubbing = false
    var begin: (() -> Void)?
    var move: ((CGFloat) -> Void)?
    var end: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityLabel = L10n.string("keyboard.scrollbar")
        accessibilityTraits = .adjustable
        addGestureRecognizer(ScrollTouch(target: nil, action: nil))
        thumb.isUserInteractionEnabled = false
        thumb.layer.anchorPoint = CGPoint(x: 1, y: 0.5)
        thumb.bounds.size.width = 3
        thumb.layer.cornerRadius = 1.5
        thumb.backgroundColor = UIColor.label.withAlphaComponent(0.5)
        addSubview(thumb)
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { finish() }
        else { impact.prepare() }
    }

    func update(offset: CGFloat, contentHeight: CGFloat, pageHeight: CGFloat, pack: String) {
        self.pageHeight = pageHeight
        limit = max(0, contentHeight - pageHeight)
        isHidden = limit < 1 || bounds.height <= 46
        guard !isHidden else { return }
        self.offset = min(limit, max(0, offset))
        let track = bounds.height - 10
        let length = min(track - 12, max(36, track * pageHeight / contentHeight))
        travel = track - length
        // 到边缘时，滑块和列表一起压缩、回弹。
        let visible = length - min(12, abs(offset - self.offset) * 0.35)
        let top = 5 + (track - visible) * self.offset / limit
        thumb.bounds.size.height = visible
        thumb.center = CGPoint(x: bounds.width - 3, y: top + visible / 2)
        accessibilityValue = pack
    }

    func startScrubbing(at y: CGFloat, time: TimeInterval) {
        guard !isHidden, travel > 0 else { return }
        displayLink?.invalidate()
        displayLink = nil
        scrubbing = true
        startY = y
        lastY = y
        lastTime = time
        startPosition = travel * offset / limit
        motion = ScrollMomentum(position: startPosition)
        impact.impactOccurred()
        begin?()
        animateThumb()
    }

    func scrub(to y: CGFloat, time: TimeInterval) {
        guard scrubbing, travel > 0 else { return }
        let dt = time - lastTime
        if dt > 0 {
            // 平滑最近的移动速度，避免松手时的微小抖动触发滑行。
            let weight = 1 - exp(-dt / 0.035)
            motion.velocity += ((y - lastY) / dt - motion.velocity) * weight
        }
        lastTime = time
        lastY = y

        // 从轨道的任意位置起拖，先保持原位，再按剩余距离映射到两端。
        let delta = y - startY
        let room = delta > 0 ? bounds.height - startY : startY
        let remaining = delta > 0 ? travel - startPosition : startPosition
        let scale = max(1, remaining / max(1, room))
        motion.position = startPosition + delta * scale
        applyPosition()
    }

    private func applyPosition() {
        let position = min(travel, max(0, motion.position))
        let excess = motion.position - position
        // 越界量不乘贴纸总页数，长列表也只露出一小段空隙。
        let stretch = excess / (1 + abs(excess) / 48)
        move?(position / travel * limit + stretch)
    }

    func release(at time: TimeInterval) {
        guard scrubbing else { return }
        if time - lastTime > 0.075 || abs(motion.velocity) < 85 { motion.velocity = 0 }
        // 大力甩动时限制初速，缩小快速滑到尽头的概率，松手后留出更长的减速过程。
        motion.velocity = 640 * tanh(motion.velocity / 760)
        if UIAccessibility.isReduceMotionEnabled || (motion.velocity == 0 && (0...travel).contains(motion.position)) {
            finish()
            return
        }
        lastTime = CACurrentMediaTime()
        let link = CADisplayLink(target: self, selector: #selector(advance(_:)))
        displayLink = link
        link.add(to: .main, forMode: .common)
        animateThumb()
    }

    @objc private func advance(_ link: CADisplayLink) {
        let dt = min(0.05, link.targetTimestamp - lastTime)
        lastTime = link.targetTimestamp
        guard dt > 0 else { return }
        let moving = motion.step(dt, travel: travel)
        applyPosition()
        if !moving { finish() }
    }

    func stopMomentum() {
        if displayLink != nil { finish() }
    }

    func finish() {
        guard scrubbing else { return }
        displayLink?.invalidate()
        displayLink = nil
        if motion.position < 0 { move?(0) }
        if motion.position > travel { move?(limit) }
        scrubbing = false
        animateThumb()
        end?()
    }

    private func animateThumb() {
        let held = scrubbing && displayLink == nil
        let width: CGFloat = held ? 8 : 3
        let duration = UIAccessibility.isReduceMotionEnabled ? 0 : (held ? 0.09 : 0.22)
        UIView.animate(withDuration: duration, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
            self.thumb.bounds.size.width = width
            self.thumb.layer.cornerRadius = width / 2
        }
    }

    override func accessibilityIncrement() { move?(min(limit, offset + pageHeight)) }
    override func accessibilityDecrement() { move?(max(0, offset - pageHeight)) }
}

// 键盘可能延后把触摸交给普通控件。直接在手势识别器收到首个触点时抓住滑块。
private final class ScrollTouch: UIGestureRecognizer {
    private var finger: UITouch?
    private var bar: StickerScrollBar? { view as? StickerScrollBar }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        for touch in touches {
            guard finger == nil else { ignore(touch, for: event); continue }
            finger = touch
            bar?.startScrubbing(at: touch.location(in: view).y, time: touch.timestamp)
            state = .began
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard let finger, touches.contains(finger) else { return }
        bar?.scrub(to: finger.location(in: view).y, time: finger.timestamp)
        state = .changed
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        guard let finger, touches.contains(finger) else { return }
        self.finger = nil
        bar?.release(at: finger.timestamp)
        state = .ended
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        state = .cancelled
    }

    override func reset() {
        if finger != nil { bar?.finish() }
        finger = nil
        super.reset()
    }
}

// 以滑块的点数计算惯性，贴纸包数量不会改变甩动手感。
private struct ScrollMomentum {
    var position: CGFloat = 0
    var velocity: CGFloat = 0

    mutating func step(_ dt: TimeInterval, travel: CGFloat) -> Bool {
        let edge = min(travel, max(0, position))
        if edge == position {
            let friction = 4.4
            let decay = exp(-friction * dt)
            position += velocity * (1 - decay) / friction
            velocity *= decay
            return abs(velocity) > 4 || position < 0 || position > travel
        }

        // 临界阻尼弹簧，回到边界后停住，不再反向滑进列表。
        let displacement = position - edge
        let damping = 14.0
        let spring = velocity + damping * displacement
        let decay = exp(-damping * dt)
        let next = (displacement + spring * dt) * decay
        velocity = (velocity - damping * spring * dt) * decay
        if next * displacement <= 0 || (abs(next) < 0.25 && abs(velocity) < 5) {
            position = edge
            return false
        }
        position = edge + next
        return true
    }
}
