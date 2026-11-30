import AppKit
import HelmUI
import SwiftUI

/// The toolbar item's view: the span enclosing the control and `lift` more than
/// its 36 pt in height, the control at the bottom (see `SettingsToolbar`). The control is the `contentView` of the
/// strip's own glass track, and both are fresh each time the strip enters a window (a glass that re-enters draws
/// empty; a control that re-enters draws a divider between unselected segments every second entry). The attention
/// dots and the accessibility elements lie over the segments' places and take no press.
@MainActor final class TabsStrip: NSView {
    var onPick: (Int) -> Void = { _ in }
    var onAttach: (() -> Void)?

    /// The toolbar and the card's row are 52 pt high. The item is centred, so twice
    /// the card inset above the capsule moves its centre down by that inset.
    static let lift = 2 * ShellGeometry.inset

    private var control = NSSegmentedControl()
    private var glass = NSGlassEffectView()
    private var dots: [NSView] = []
    private var elements: [SegmentElement] = []
    private var declaration: HelmTabsDeclaration?
    private var widthConstraint: NSLayoutConstraint!
    private var heightConstraint: NSLayoutConstraint!
    private var trackLift = TabsStrip.lift

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 1, height: HelmTabsMetrics.height + Self.lift))
        translatesAutoresizingMaskIntoConstraints = false
        widthConstraint = widthAnchor.constraint(equalToConstant: 1)
        heightConstraint = heightAnchor.constraint(equalToConstant: HelmTabsMetrics.height + trackLift)
        NSLayoutConstraint.activate([widthConstraint, heightConstraint])
        control = makeControl()
        glass.contentView = control
        glass.cornerRadius = HelmTabsMetrics.height / 2
        addSubview(glass)
        setAccessibilityElement(false)
    }

    private func makeControl() -> NSSegmentedControl {
        let control = NSSegmentedControl()
        control.trackingMode = .selectOne
        control.controlSize = .extraLarge
        // `.capsule`: with the default style even a fresh control draws a divider between unselected segments at times.
        control.segmentStyle = .capsule
        if #available(macOS 27, *) {
            // The automatic role highlights icon segments in place instead of moving the tab lens.
            control.role = .tabs
        }
        control.target = self
        control.action = #selector(picked(_:))
        control.setAccessibilityElement(false)
        return control
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        let fresh = NSGlassEffectView()
        fresh.cornerRadius = HelmTabsMetrics.height / 2
        fresh.frame = glass.frame
        glass.contentView = nil
        control = makeControl()
        fresh.contentView = control
        glass.removeFromSuperview()
        addSubview(fresh, positioned: .below, relativeTo: nil)
        glass = fresh
        apply(declaration)
        onAttach?()
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    var segmentCountForTesting: Int { control.segmentCount }
    func labelForTesting(_ index: Int) -> String? { control.label(forSegment: index) }
    func hasDotForTesting(_ index: Int) -> Bool { dots.indices.contains(index) && !dots[index].isHidden }
    func dotAlphaForTesting(_ index: Int) -> CGFloat { dots[index].alphaValue }
    var selectedSegmentForTesting: Int { control.selectedSegment }
    var widthForTesting: CGFloat { widthConstraint.constant }

    var trackWidth: CGFloat { glass.frame.width }

    @discardableResult func reserveWidth(_ width: CGFloat) -> Bool {
        guard widthConstraint.constant != width else { return false }
        widthConstraint.constant = width
        return true
    }

    /// Move the track, dots and AX hit frames together, without reconfiguring the native control.
    func placeTrack(at x: CGFloat) {
        placeTrack(at: NSPoint(x: x, y: trackLift))
    }

    func setCardInset(_ inset: CGFloat) {
        let lift = 2 * inset
        guard lift != trackLift else { return }
        trackLift = lift
        heightConstraint.constant = HelmTabsMetrics.height + lift
        placeTrack(at: NSPoint(x: glass.frame.minX, y: lift))
    }

    private func placeTrack(at origin: NSPoint) {
        let dx = origin.x - glass.frame.minX
        let dy = origin.y - glass.frame.minY
        guard dx != 0 || dy != 0 else { return }
        glass.setFrameOrigin(origin)
        for dot in dots { dot.frame = dot.frame.offsetBy(dx: dx, dy: dy) }
        for element in elements {
            element.setAccessibilityFrameInParentSpace(element.accessibilityFrameInParentSpace().offsetBy(dx: dx, dy: dy))
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // The extra width is not a tab. Let the native viewer handle it as empty space.
        guard let parent = superview else { return nil }
        let x = convert(point, from: parent).x
        guard x >= glass.frame.minX, x < glass.frame.maxX else { return nil }
        return super.hitTest(point)
    }

    /// The actual capsule, not the taller toolbar item that carries it.
    func trackGeometry(in content: NSView) -> (frame: CGRect, midpoint: CGFloat) {
        let box = glass.convert(glass.bounds, to: content)
        let y = content.isFlipped ? box.minY - content.bounds.minY : content.bounds.maxY - box.maxY
        let frame = CGRect(x: box.minX - content.bounds.minX, y: y, width: box.width, height: box.height)
        // Converting the whole rect can round the two edges separately. Read the midpoint as a point.
        let center = NSPoint(x: glass.bounds.midX, y: glass.bounds.midY)
        let midpoint = glass.convert(center, to: nil).x - content.convert(content.bounds.origin, to: nil).x
        return (frame, midpoint)
    }

    func select(_ index: Int) {
        control.selectedSegment = index
        refreshElements(segmentGeometry())
    }

    @objc private func picked(_ sender: NSSegmentedControl) { onPick(sender.selectedSegment) }

    /// Every segment from the declaration, the count first; nil leaves the strip as it is (the item is hidden).
    func apply(_ declaration: HelmTabsDeclaration?) {
        self.declaration = declaration
        guard let declaration else { return }
        let tabs = declaration.tabs
        let style = declaration.style
        let widths: [CGFloat]
        if #available(macOS 27, *) {
            widths = HelmTabsMetrics.tabWidths(tabs, style)
        } else {
            widths = HelmTabsMetrics.widths(tabs, style)
        }
        control.segmentCount = tabs.count
        for (index, tab) in tabs.enumerated() {
            control.setWidth(widths[index], forSegment: index)
            control.setLabel(style == .icons ? "" : tab.title, forSegment: index)
            let size: CGFloat = style == .icons ? HelmTabNumbers.iconSize : HelmTabNumbers.wordSize
            // Match the Flat strip's symbol scale rather than inheriting the extra-large control's scale.
            var image = style == .text ? nil : Self.configuredSymbol(tab.symbol, pointSize: size)
            if #available(macOS 27, *), style == .iconsAndText, let symbol = image {
                image = Self.spacedSymbol(symbol, named: tab.symbol, pointSize: size,
                                          direction: control.userInterfaceLayoutDirection)
            }
            control.setImage(image, forSegment: index)
            control.setToolTip(style == .icons ? tab.title : nil, forSegment: index)
        }
        control.selectedSegment = tabs.firstIndex { $0.id == declaration.selected } ?? -1
        control.isEnabled = declaration.enabled
        let total = HelmTabsMetrics.total(tabs, style)
        if total != trackWidth {
            glass.frame = NSRect(x: 0, y: trackLift, width: total, height: HelmTabsMetrics.height)
            reserveWidth(total)
        }
        let segments = segmentGeometry()
        layoutDots(segments)
        refreshElements(segments)
    }

    private nonisolated static func configuredSymbol(_ name: String, pointSize: CGFloat) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: pointSize, weight: .regular, scale: .medium))
    }

    /// AppKit ignores alignment edits on a system symbol here. A wider template adds the missing 4 pt
    /// without changing the native label or lens. Keep the source's height and baseline; put the space next to the word.
    private static func spacedSymbol(_ symbol: NSImage, named symbolName: String, pointSize: CGFloat,
                                     direction: NSUserInterfaceLayoutDirection) -> NSImage {
        let gap: CGFloat = 4
        let source = symbol.size
        let canvas = NSSize(width: source.width + gap, height: source.height)
        let left = direction == .rightToLeft ? gap : 0
        // AppKit can call this on any drawing thread. Create the source image on that thread for each draw.
        let image = NSImage(size: canvas, flipped: false) { @Sendable [canvas, source, left, direction, symbolName, pointSize] rect in
            guard let symbol = TabsStrip.configuredSymbol(symbolName, pointSize: pointSize) else { return false }
            let scaleX = rect.width / canvas.width
            symbol.draw(in: NSRect(x: rect.minX + left * scaleX, y: rect.minY,
                                   width: source.width * scaleX, height: rect.height),
                        from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false,
                        hints: [.userInterfaceLayoutDirection: direction.rawValue])
            return true
        }
        image.isTemplate = symbol.isTemplate
        var alignment = symbol.alignmentRect
        alignment.size.width += gap
        image.alignmentRect = alignment
        return image
    }

    private struct SegmentGeometry {
        let center: CGFloat
        let hitFrame: NSRect
    }

    private func segmentGeometry() -> [SegmentGeometry] {
        let inset, gap, endPadding: CGFloat
        if #available(macOS 27, *) {
            // AppKit adds the same inset and gaps that total already budgets for Flat.
            inset = HelmTabNumbers.plate
            gap = HelmTabNumbers.gap
            endPadding = inset
        } else {
            inset = HelmTabsMetrics.trackInset
            gap = 0
            endPadding = 0
        }
        var x = glass.frame.minX + inset
        return (0..<control.segmentCount).map { index in
            let width = control.width(forSegment: index)
            // Keep the pill's center for the dot. On 27+ AX targets split each gap and reach the track edges.
            let before = index == 0 ? endPadding : gap / 2
            let after = index == control.segmentCount - 1 ? endPadding : gap / 2
            let segment = SegmentGeometry(center: x + width / 2,
                                          hitFrame: NSRect(x: x - before, y: trackLift, width: before + width + after,
                                                           height: HelmTabsMetrics.height))
            x += width + gap
            return segment
        }
    }

    private func layoutDots(_ segments: [SegmentGeometry]) {
        guard let declaration else { return }
        while dots.count < declaration.tabs.count {
            let dot = DotView(frame: NSRect(x: 0, y: 0, width: HelmTabsMetrics.dot, height: HelmTabsMetrics.dot))
            addSubview(dot)
            dots.append(dot)
        }
        let size = HelmTabsMetrics.dot
        for (index, dot) in dots.enumerated() {
            guard index < declaration.tabs.count else { dot.isHidden = true; continue }
            let tab = declaration.tabs[index]
            dot.isHidden = !tab.needsAttention
            // The control centres the label, so the dot stands `dotGap` after it, centred on the row as `.flat`'s
            // is; on a glyph alone it sits on the glyph's top right, as `.flat`'s does.
            let mid = segments[index].center
            if declaration.style == .icons {
                dot.frame = NSRect(x: mid + 7, y: trackLift + 8, width: size, height: size)
            } else {
                dot.frame = NSRect(x: mid + HelmTabsMetrics.labelHalf(tab, declaration.style) + HelmTabsMetrics.dotGap,
                                   y: trackLift + (HelmTabsMetrics.height - size) / 2, width: size, height: size)
            }
            // Dimmed with the control, as `.flat`'s group is.
            dot.alphaValue = declaration.enabled ? 1 : HelmTabNumbers.dimmed
        }
        recolourDots()
    }

    private func recolourDots() {
        let increased = declaration?.increasedContrast ?? false
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let color = NSColor(HelmSignal.warning(increased: increased)).cgColor
            for dot in dots { dot.layer?.backgroundColor = color }
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        recolourDots()
    }

    // MARK: - accessibility

    private func refreshElements(_ segments: [SegmentGeometry]) {
        guard let declaration else { elements = []; return }
        elements = declaration.tabs.enumerated().map { index, tab in
            let element = SegmentElement()
            element.setAccessibilityRole(.radioButton)
            element.setAccessibilityLabel(tab.title)
            element.setAccessibilityHelp(tab.attentionNote)
            element.setAccessibilityValue(control.selectedSegment == index ? 1 : 0)
            element.setAccessibilityParent(self)
            element.setAccessibilityEnabled(declaration.enabled)
            element.setAccessibilityFrameInParentSpace(segments[index].hitFrame)
            element.press = { [weak self] in
                guard let self, declaration.enabled else { return false }
                self.control.selectedSegment = index
                self.onPick(index)
                return true
            }
            return element
        }
    }

    override func accessibilityChildren() -> [Any]? { elements }
    override func isAccessibilityElement() -> Bool { false }
}

/// A segment as VoiceOver sees it: a radio button with its title, selected state and a press.
final class SegmentElement: NSAccessibilityElement {
    var press: () -> Bool = { false }
    override func accessibilityPerformPress() -> Bool { press() }
}

/// The attention dot: a layer's fill, and it answers no press.
private final class DotView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 3
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError("not supported") }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The leading spacer item's view: as wide as its constraint says.
final class LeadSpacer: NSView {
    private var widthConstraint: NSLayoutConstraint!
    var width: CGFloat {
        get { widthConstraint.constant }
        set { widthConstraint.constant = newValue }
    }
    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 1, height: 1))
        translatesAutoresizingMaskIntoConstraints = false
        widthConstraint = widthAnchor.constraint(equalToConstant: 1)
        NSLayoutConstraint.activate([widthConstraint, heightAnchor.constraint(equalToConstant: 1)])
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError("not supported") }
}
