import AppKit
import HelmUI

/// A broad pointer target at the seam, with a separate pill on the sidebar side.
@MainActor final class SidebarResizeHandle: NSView {
    static let hoverSize = CGSize(width: 40, height: 128)
    private static let dragSize = CGSize(width: 26, height: 72)
    private static let pillSize = CGSize(width: 4, height: 28)
    private static let pillGap: CGFloat = 3
    private static let visibleOpacity: Float = 0.55
    var readWidth: (() -> CGFloat)?
    var drag: ((_ startWidth: CGFloat, _ proposedWidth: CGFloat, _ finished: Bool) -> Void)?
    private let pill = CALayer()
    private var tracking: NSTrackingArea?
    private var hovered = false
    private var start: (x: CGFloat, width: CGFloat)?
    private var moved = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        pill.opacity = 0
        pill.cornerRadius = Self.pillSize.width / 2
        layer?.addSublayer(pill)
        updatePillColor()
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    override var mouseDownCanMoveWindow: Bool { false }

    private var dragRect: NSRect {
        let size = Self.dragSize
        return CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                      width: size.width, height: size.height)
    }

    // Hover may reveal the pill from farther away without stealing clicks from the card or sidebar.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard dragRect.contains(convert(point, from: superview)) else { return nil }
        return super.hitTest(point)
    }

    override func layout() {
        super.layout()
        let size = Self.pillSize
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pill.frame = CGRect(x: bounds.midX - Self.pillGap - size.width,
                            y: bounds.midY - size.height / 2, width: size.width, height: size.height)
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updatePillColor()
    }

    private func updatePillColor() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            pill.backgroundColor = NSColor.secondaryLabelColor.cgColor
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let tracking = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeInKeyWindow,
                                                             .mouseEnteredAndExited],
                                      owner: self, userInfo: nil)
        addTrackingArea(tracking)
        self.tracking = tracking
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if !isHidden { addCursorRect(dragRect, cursor: .resizeLeftRight) }
    }
    override func mouseEntered(with event: NSEvent) {
        hovered = !isHidden
        updateVisibility()
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        updateVisibility()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        reset()
    }

    func reset() {
        start = nil
        moved = false
        hovered = false
        updateVisibility(animated: false)
    }

    override func mouseDown(with event: NSEvent) {
        guard let width = readWidth?() else { return }
        start = (event.locationInWindow.x, width)
        moved = false
        updateVisibility()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let delta = event.locationInWindow.x - start.x
        guard moved || delta != 0 else { return }
        moved = true
        NSCursor.resizeLeftRight.set()
        drag?(start.width, start.width + delta, false)
    }

    override func mouseUp(with event: NSEvent) {
        if let start, moved { drag?(start.width, start.width + event.locationInWindow.x - start.x, true) }
        start = nil
        moved = false
        superview?.layoutSubtreeIfNeeded()
        hovered = !isHidden && bounds.contains(convert(event.locationInWindow, from: nil))
        updateVisibility()
    }

    private func updateVisibility(animated: Bool = true) {
        let opacity: Float = hovered || start != nil ? Self.visibleOpacity : 0
        let previous = pill.presentation()?.opacity ?? pill.opacity
        let canAnimate = animated && HelmMotion.moves(reduceMotion: HelmMotion.reduceMotion)
        guard opacity != pill.opacity || !canAnimate else { return }
        pill.removeAnimation(forKey: "opacity")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pill.opacity = opacity
        CATransaction.commit()
        guard canAnimate, previous != opacity else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = previous
        fade.toValue = opacity
        fade.timingFunction = HelmMotion.interfaceCurve
        fade.duration = HelmMotion.interfaceDuration
        pill.add(fade, forKey: "opacity")
    }
}
