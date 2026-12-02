import AppKit
import HelmUI

/// **The one owner of the window's three buttons: where they stand, whether they show, and the capsule
/// that stands in for them in the rail.** Among the `Shell*` files nothing else writes their frames or
/// reads `standardWindowButton`.
///
/// Expanded, the buttons stand `ShellGeometry.buttonShift` right and `buttonDrop` down of where AppKit
/// puts them (their *home*). In the rail they keep their row and stand under a closed capsule of three
/// dots, at alpha 0; the pointer in the capsule's hover zone opens the capsule around them and shows the
/// real buttons, and the capsule answers no hit, so a press there is meant to reach them. Not measured: a
/// real pointer, the hover glyphs, a click and the zoom button's menu on a button that was at alpha 0.
/// While the sidebar's width travels to a fold, `ShellContentView` asks for the rail's placement from the turn of the
/// flip until the target width is written, or a cut or the view's move to another window ends the travel, in both
/// directions, so the placement changes once, at the travel's start or its end.
///
/// **Held by origin, on both axes.** Measured: AppKit puts the buttons back at its own origins (below).
/// A change of the titlebar's height moves the home on both axes (measured in a window never shown).
/// Assumed: that it does the same in a shown window and in full screen.
/// Every placement writes each button's origin: its home plus the offset. A write to a button's origin that
/// this object did not make and that reaches it (`NSView.frameDidChangeNotification`, an origin other than
/// the one written here) is taken for AppKit's: it becomes the new home and is answered in the same turn
/// with the placement. That answer does not hold every write AppKit makes:
/// the one inside an alpha write, below, left the zoom button at AppKit's origin, and why the answer missed
/// it is not measured. AppKit writing an origin in a shown window is not measured. This object's own writes
/// are told by `isPlacing` and by their value, so answering cannot loop. Measured in an unshown window: a
/// write to a button's alpha makes AppKit put the buttons back at its own origins. So
/// every placement, and every hover change made without an animation, ends by putting back each button that
/// stands elsewhere, after the last alpha write. An animated change does it once at once and once more when
/// the animation completes.
///
/// **Hover is an event-stream value.** `isOpen` is set by the tracking area's enter and exit, cleared by
/// leaving the rail, by full screen and by `attach(to: nil)`, and read again from the pointer's place in
/// every `place(rail:)` of a visible window, so an exit that never came is healed by the next layout.
///
/// In full screen `place(rail:)` writes no frame and forgets the targets, the buttons' alpha goes back to 1
/// and the capsule is hidden: the buttons are the system's there. By reading, not run: an animation's
/// completion that lands after full screen is entered and before the next `place(rail:)` still writes the
/// old targets, and `attach(to:)` writes the recorded homes in any state. Not run in a full-screen window.
/// Reduce Motion changes the capsule's size in the same turn, without an animation. The dots' ink follows
/// the window's state, the system's control tint and the capsule's appearance, read again when the
/// appearance or the system's colours change.
/// `attach(to:)` stops every observer; `deinit` removes the notification tokens.
@MainActor
final class ShellWindowButtons {

    /// The capsule's three rectangles in the content's coordinates.
    struct Capsule: Equatable {
        var closed: CGRect
        var open: CGRect
        var hoverZone: CGRect
    }

    /// Where Helm holds the buttons for one home.
    struct Placement: Equatable {
        /// From AppKit's home; x right, y down.
        var offset: CGSize
        /// Nil: expanded, or a rail whose capsule cannot open onto the buttons (their home above the content).
        var capsule: Capsule?
    }

    /// The placement for `home`, the union of the three buttons where AppKit puts them in the content's
    /// coordinates. Nil when `home` is nil, empty, null or not a finite place: nothing is moved or hidden.
    /// `toolbar`: AppKit put them there with the window's toolbar on, `ShellGeometry.toolbarShift` further right
    /// and down than without it. The place Helm holds them is the same either way, judged by the window's own
    /// state, never the stored look: the offset is the flat one from the home less the shift, so it is absolute.
    /// The settings window wears its toolbar under both looks, so every home it reads is a toolbar one.
    nonisolated static func placed(home: CGRect?, rail: Bool, toolbar: Bool = false) -> Placement? {
        guard let home, !home.isNull, !home.isInfinite, home.width > 0, home.height > 0,
              [home.minX, home.minY, home.width, home.height].allSatisfy(\.isFinite) else { return nil }
        let shift = toolbar ? ShellGeometry.toolbarShift : .zero
        let flat = home.offsetBy(dx: -shift.width, dy: -shift.height)
        let held = ShellGeometry.buttonsOffset(home: flat, rail: rail)
        let offset = CGSize(width: held.width - shift.width, height: held.height - shift.height)
        let buttons = flat.offsetBy(dx: held.width, dy: held.height)
        guard rail, home.minY >= 0 else { return Placement(offset: offset, capsule: nil) }
        return Placement(offset: offset,
                         capsule: Capsule(closed: ShellGeometry.capsuleClosedFrame(buttons: buttons),
                                          open: ShellGeometry.capsuleOpenFrame(buttons: buttons),
                                          hoverZone: ShellGeometry.capsuleHoverZone(buttons: buttons)))
    }

    struct FoldAppearance {
        let offset: CGSize
        let capsule: Capsule
        let plate: CGRect
        let dots: CGFloat
        let buttons: CGFloat
    }

    nonisolated static func foldAppearance(home: CGRect, amount: CGFloat, toolbar: Bool) -> FoldAppearance? {
        guard let expanded = placed(home: home, rail: false, toolbar: toolbar),
              let folded = placed(home: home, rail: true, toolbar: toolbar),
              let capsule = folded.capsule else { return nil }
        func mix(_ start: CGFloat, _ end: CGFloat) -> CGFloat { start + (end - start) * amount }
        let open = capsule.open.offsetBy(dx: expanded.offset.width - folded.offset.width,
                                         dy: expanded.offset.height - folded.offset.height)
        let closed = capsule.closed
        return FoldAppearance(offset: CGSize(width: mix(expanded.offset.width, folded.offset.width),
                                             height: mix(expanded.offset.height, folded.offset.height)),
                              capsule: capsule,
                              plate: CGRect(x: mix(open.minX, closed.minX), y: mix(open.minY, closed.minY),
                                            width: mix(open.width, closed.width),
                                            height: mix(open.height, closed.height)),
                              dots: amount, buttons: 1 - amount)
    }

    /// The hover-zone view: the plate and three dots. It is the content view's topmost subview and answers
    /// no click.
    var capsule: NSView { view }

    /// Whether the capsule is open, the real buttons showing.
    private var isOpen = false

    private let view = CapsuleView()
    private weak var window: NSWindow?
    private var watched: [Watch] = []
    /// Read in `deinit`, which Swift 6 treats as nonisolated even on a `@MainActor` class.
    nonisolated(unsafe) private var tokens: [NSObjectProtocol] = []
    /// Where AppKit puts each button, and where this object last put it, in the button's superview.
    private var homes: [ObjectIdentifier: CGPoint] = [:]
    /// Whether the window wore its toolbar when a home was read: AppKit's place differs by it (`placed`). Judged by
    /// `toolbar?.isVisible`, never `toolbar != nil`: when a toolbar is assigned or removed, AppKit moves the buttons
    /// and posts the frame change while `window.toolbar` still holds the old value, but `isVisible` already
    /// answers the new state. The settings window assigns its toolbar once and keeps it under both looks.
    private var homesUnderToolbar: [ObjectIdentifier: Bool] = [:]
    private var wanted: [ObjectIdentifier: CGPoint] = [:]
    private var isPlacing = false
    private var foldAmount: CGFloat = 0
    private var current: Placement?
    private var applied: Applied?

    private struct Watch {
        let button: NSButton
        let postedFrameChanges: Bool
    }

    /// What the capsule and the buttons last showed, so a layout that changes nothing writes nothing and
    /// cannot cut a running animation short.
    private struct Applied: Equatable {
        var plate: CGRect
        var plateAlpha: CGFloat = 1
        var dots: CGFloat
        var buttons: CGFloat
    }

    init() {
        view.isHidden = true
        view.onHover = { [weak self] inside in self?.hover(inside) }
    }

    deinit {
        for token in tokens { NotificationCenter.default.removeObserver(token) }
    }

    // MARK: - the window

    /// Starts watching `window`'s buttons, its full screen and the system's colours, and reads the dots' ink
    /// again. Every call, the same window and nil included, first stops every observer, puts the buttons back
    /// home at alpha 1 and hides the capsule; it places nothing, the next `place(rail:)` does.
    func attach(to window: NSWindow?) {
        detach()
        guard let window else { return }
        self.window = window
        for name in [NSWindow.willEnterFullScreenNotification, NSWindow.didEnterFullScreenNotification,
                     NSWindow.didExitFullScreenNotification] {
            tokens.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: nil) {
                [weak self] _ in
                MainActor.assumeIsolated { self?.view.superview?.needsLayout = true }
            })
        }
        tokens.append(NotificationCenter.default.addObserver(
            forName: NSColor.systemColorsDidChangeNotification, object: nil, queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.systemColorsDidChange() }
        })
        view.redrawInk()
        watch(Self.standardButtons(of: window))
    }

    /// What the observer of `NSColor.systemColorsDidChangeNotification` calls: the dots are read again, the
    /// window's state and the placement unchanged.
    func systemColorsDidChange() {
        view.redrawInk()
    }

    private func detach() {
        for token in tokens { NotificationCenter.default.removeObserver(token) }
        tokens = []
        let list = watched
        watched = []
        isPlacing = true
        for item in list {
            item.button.postsFrameChangedNotifications = item.postedFrameChanges
            if let home = homes[ObjectIdentifier(item.button)] { item.button.setFrameOrigin(home) }
            item.button.alphaValue = 1
        }
        isPlacing = false
        homes = [:]
        homesUnderToolbar = [:]
        wanted = [:]
        current = nil
        applied = nil
        isOpen = false
        view.isHidden = true
        window = nil
    }

    private static func standardButtons(of window: NSWindow) -> [NSButton] {
        [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
            .compactMap { window.standardWindowButton($0) }
            .filter { $0.window === window && $0.superview != nil && !$0.isHidden }
    }

    private func watch(_ buttons: [NSButton]) {
        for button in buttons where !watched.contains(where: { $0.button === button }) {
            watched.append(Watch(button: button, postedFrameChanges: button.postsFrameChangedNotifications))
            button.postsFrameChangedNotifications = true
            tokens.append(NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification, object: button, queue: nil
            ) { [weak self, weak button] _ in
                MainActor.assumeIsolated {
                    if let button { self?.frameChanged(button) }
                }
            })
        }
    }

    /// A button's frame changed. Its origin where this object put it is this object's own write; any other
    /// is taken for AppKit's, so it becomes the button's home and the placement is applied again.
    private func frameChanged(_ button: NSButton) {
        guard !isPlacing else { return }
        let id = ObjectIdentifier(button)
        if let want = wanted[id], abs(want.x - button.frame.origin.x) < 0.5,
           abs(want.y - button.frame.origin.y) < 0.5 { return }
        homes[id] = button.frame.origin
        homesUnderToolbar[id] = window?.toolbar?.isVisible == true
        applied = nil
        place(foldAmount: foldAmount)
        view.superview?.needsLayout = true
    }

    // MARK: - placing

    /// Puts the buttons and the capsule where `rail` says; holds nothing (`release()`) in full screen,
    /// with no window, with a button missing or hidden, or with no place for the home.
    func place(rail: Bool) {
        place(foldAmount: rail ? 1 : 0)
    }

    /// Intermediate appearances are written directly by the sidebar's display link, not by a second clock.
    func place(foldAmount: CGFloat) {
        self.foldAmount = foldAmount
        guard let window, let content = view.superview, !window.styleMask.contains(.fullScreen) else {
            return release()
        }
        let buttons = Self.standardButtons(of: window)
        guard buttons.count == 3 else { return release() }
        watch(buttons)
        var home = CGRect.null
        for button in buttons {
            let id = ObjectIdentifier(button)
            if homes[id] == nil {
                homes[id] = button.frame.origin
                homesUnderToolbar[id] = window.toolbar?.isVisible == true
            }
            guard let superview = button.superview, let origin = homes[id] else { return release() }
            home = home.union(content.convert(CGRect(origin: origin, size: button.frame.size), from: superview))
        }
        let underToolbar = buttons.first.flatMap { homesUnderToolbar[ObjectIdentifier($0)] } ?? false
        let morph = foldAmount > 0 && foldAmount < 1
            ? Self.foldAppearance(home: home, amount: foldAmount, toolbar: underToolbar) : nil
        guard let placement = morph.map({ Placement(offset: $0.offset, capsule: $0.capsule) })
                ?? Self.placed(home: home, rail: foldAmount == 1, toolbar: underToolbar) else { return release() }
        current = placement

        isPlacing = true
        for button in buttons {
            let id = ObjectIdentifier(button)
            guard let superview = button.superview, let origin = homes[id] else { continue }
            let from = superview.convert(CGPoint.zero, from: content)
            let to = superview.convert(CGPoint(x: placement.offset.width, y: placement.offset.height), from: content)
            let target = CGPoint(x: origin.x + to.x - from.x, y: origin.y + to.y - from.y)
            wanted[id] = target
            if abs(button.frame.origin.x - target.x) > 0.01 || abs(button.frame.origin.y - target.y) > 0.01 {
                button.setFrameOrigin(target)
            }
        }
        isPlacing = false

        if let zone = placement.capsule {
            view.isHidden = false
            if view.frame != zone.hoverZone { view.frame = zone.hoverZone }
            view.layoutDots(around: zone.closed.offsetBy(dx: -zone.hoverZone.minX, dy: -zone.hoverZone.minY))
            if let morph {
                isOpen = false
                show(Applied(plate: morph.plate.offsetBy(dx: -zone.hoverZone.minX, dy: -zone.hoverZone.minY),
                             plateAlpha: morph.dots, dots: morph.dots, buttons: morph.buttons), animated: false)
            } else {
                if window.isVisible {
                    isOpen = view.bounds.contains(view.convert(window.mouseLocationOutsideOfEventStream, from: nil))
                }
                show(animated: false)
            }
        } else {
            giveBack(buttons)
        }
        holdOrigins()
    }

    /// Writes each watched button's origin to where it was placed, when it stands elsewhere: once, in
    /// order. No write of its own is answered: `isPlacing` is set, and `frameChanged` tells the same write by
    /// its value as well, so nothing here can repeat.
    private func holdOrigins() {
        isPlacing = true
        defer { isPlacing = false }
        for item in watched where item.button.superview != nil {
            guard let target = wanted[ObjectIdentifier(item.button)] else { continue }
            let origin = item.button.frame.origin
            if abs(origin.x - target.x) > 0.01 || abs(origin.y - target.y) > 0.01 {
                item.button.setFrameOrigin(target)
            }
        }
    }

    /// Nothing is held: the buttons show, the capsule is hidden and shut. The targets are forgotten too:
    /// `holdOrigins` writes only what `wanted` holds, so a running animation's completion, which reaches it
    /// after this, finds nothing to write until the next placement sets the targets again.
    private func release() {
        current = nil
        wanted = [:]
        giveBack(watched.map(\.button))
    }

    private func giveBack(_ buttons: [NSButton]) {
        isOpen = false
        applied = nil
        view.isHidden = true
        isPlacing = true
        defer { isPlacing = false }
        for button in buttons where button.alphaValue != 1 { button.alphaValue = 1 }
    }

    /// The dots' ink: coloured while the window appears active (one neutral under Graphite), grey while it
    /// does not. Always reads the tint (every assignment to `active`, an equal value too, redraws the dots)
    /// and applies the placement again.
    func setWindowAppearsActive(_ active: Bool) {
        view.active = active
        place(foldAmount: foldAmount)
    }

    /// What the tracking area's enter and exit call. Without a capsule there is nothing to open.
    func hover(_ inside: Bool) {
        guard foldAmount == 1, current?.capsule != nil else {
            isOpen = false
            return
        }
        guard inside != isOpen else { return }
        isOpen = inside
        show(animated: true)
        holdOrigins()
    }

    /// The plate, the dots and the real buttons for `isOpen`: only what differs from the last time is
    /// written, and it is animated only when asked to and Reduce Motion is off.
    private func show(animated: Bool) {
        guard let zone = current?.capsule else { return }
        let rect = (isOpen ? zone.open : zone.closed).offsetBy(dx: -zone.hoverZone.minX, dy: -zone.hoverZone.minY)
        show(Applied(plate: rect, dots: isOpen ? 0 : 1, buttons: isOpen ? 1 : 0), animated: animated)
    }

    private func show(_ target: Applied, animated: Bool) {
        guard target != applied else { return }
        applied = target
        view.plate.cornerRadius = target.plate.height / 2
        view.plate.alphaValue = target.plateAlpha
        let real = watched.map(\.button)
        guard animated, HelmMotion.moves(reduceMotion: HelmMotion.reduceMotion) else {
            view.plate.frame = target.plate
            for dot in view.dots { dot.alphaValue = target.dots }
            // AppKit may reset the standard button origins as a side effect of an alpha write.
            // Do not mistake that for a new home while advancing the sidebar fold.
            isPlacing = true
            defer { isPlacing = false }
            for button in real { button.alphaValue = target.buttons }
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = HelmMotion.interfaceDuration
            context.timingFunction = HelmMotion.interfaceCurve
            view.plate.animator().frame = target.plate
            for dot in view.dots { dot.animator().alphaValue = target.dots }
            for button in real { button.animator().alphaValue = target.buttons }
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.holdOrigins() }
        })
    }
}

/// The capsule's view: a glass plate and three dots, flipped like the content, hit by nothing, hidden from
/// accessibility (the real buttons stay in the tree), with one tracking area over its bounds.
private final class CapsuleView: NSView {
    let plate = NSGlassEffectView()
    let dots = (0..<3).map { _ in NSView() }
    var onHover: ((Bool) -> Void)?

    /// Whether the window appears active.
    var active = true {
        didSet { redrawInk() }
    }

    /// The dots' side and the gap between them.
    private static let dot: CGFloat = 6
    private static let gap: CGFloat = 4

    /// The ink of the dots while the window is active and the tint is not Graphite, in the order of the
    /// system's close, minimise and zoom buttons. The design system has no token for them;
    /// `AppearancePicker.swift` draws the same three lights from literals of its own, which are not these
    /// values. These are read nowhere else.
    private static let coloured = [NSColor(srgbRed: 1.0, green: 0.37, blue: 0.34, alpha: 1),
                                   NSColor(srgbRed: 1.0, green: 0.74, blue: 0.18, alpha: 1),
                                   NSColor(srgbRed: 0.16, green: 0.78, blue: 0.25, alpha: 1)]

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        plate.style = .regular
        addSubview(plate)
        for dot in dots {
            dot.wantsLayer = true
            dot.layer?.cornerRadius = Self.dot / 2
            addSubview(dot)
        }
        setAccessibilityElement(false)
        redrawInk()
    }

    required init?(coder: NSCoder) { fatalError("CapsuleView is built in code") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        redrawInk()
    }

    /// The dots in a row, centred on `closed`.
    func layoutDots(around closed: CGRect) {
        let width = Self.dot * CGFloat(dots.count) + Self.gap * CGFloat(dots.count - 1)
        for (i, dot) in dots.enumerated() {
            dot.frame = CGRect(x: closed.midX - width / 2 + CGFloat(i) * (Self.dot + Self.gap),
                               y: closed.midY - Self.dot / 2, width: Self.dot, height: Self.dot)
        }
    }

    /// The opacity of the label colour that is the one neutral for all three dots while the window is active
    /// under Graphite, as the system's graphite buttons are three equal dots. Not measured from AppKit's own
    /// buttons (an unshown window draws only their inactive state): the design system has no neutral for it,
    /// so it is a choice, above the inactive grey's opacity. The colour is made in `redrawInk`, because the
    /// label colour is a different colour in each appearance.
    private static let graphiteAlpha: CGFloat = 0.55

    /// The inks are colours of one appearance, so they are resolved here and again when it changes or the
    /// window's state or the system's colours do.
    func redrawInk() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let graphite = Array(repeating: NSColor.labelColor.withAlphaComponent(Self.graphiteAlpha), count: 3)
            let lit = NSColor.currentControlTint == .graphiteControlTint ? graphite : Self.coloured
            let inks = active ? lit : Array(repeating: NSColor.labelColor.withAlphaComponent(0.25), count: 3)
            for (dot, ink) in zip(dots, inks) { dot.layer?.backgroundColor = ink.cgColor }
        }
    }
}
