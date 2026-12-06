import AppKit
import HelmRuntime
import HelmUI

/// **The shell's content view: the system's sidebar material as the window's ground, the sidebar on it,
/// and the opaque card inset from the window's edge, with the pane clipped inside
/// the card to the card's corners.** Every frame comes from `ShellGeometry`; the
/// view holds no radius of its own, it cuts the card from the window's corner and
/// applies it to the card and to the clip in one place, `apply(_:)`.
///
/// **The corner.** On macOS 27 it is the token `HelmRadius.window`, decided once
/// in `init`: nothing is read and no line is written. On macOS 26 it is
/// `WindowCorner`'s reading in `layout()` (not testable here, no such machine).
///
/// Subviews, bottom to top: the ground; the sidebar, as wide as the card's x
/// so the two cannot part; the card, and inside it the clip,
/// and inside that the pane; last, the window buttons' capsule
/// (`ShellWindowButtons`), above everything and hit by nothing.
/// The card carries the edge and shadow and never masks. The clip rounds the
/// material and the pane together. The sidebar and the pane are handed in;
/// this view names no page and builds no toolbar.
///
/// **The pane starts where AppKit's strip ends:** this view adds nothing to the
/// pane's top safe-area inset, and both hosting controllers take none from the
/// title bar (`safeAreaRegions = []`, `SettingsWindow`), so the pane and the
/// sidebar start at the same y under both looks. The window buttons' frames are
/// `ShellWindowButtons`'s alone.
///
/// **One reader on macOS 26.** `layout()` reads the corner, whoever asked for
/// the layout; events only ask (`needsLayout = true`).
///
/// **The fold is the width travelling.** `fold(to:animated:)` writes no frame:
/// it starts `foldLink`, whose calls write `sidebarWidth` (`tick`), and every
/// write asks for a layout, so `layout()` is the one writer of frames. The same
/// width drives the window buttons' morph into the rail capsule.
///
/// **Not-a-number.** A sidebar width that is not a number is `ShellGeometry`'s
/// business (`cardFrame` reads it as 0), and the sidebar's frame is cut from the
/// card's x, so it is finite whenever the card's is. A radius the window
/// answers as not-a-number is a rung that did not answer
/// (`WindowCorner.read`), never a radius.
@MainActor
final class ShellContentView: NSView {

    /// The sidebar's width; the view does not clamp it. Setting it asks for a layout, and writing the
    /// width a fold is travelling to ends that fold's claim on the buttons (`foldTarget`).
    private var sidebarWidth: CGFloat = ShellGeometry.defaultSidebarWidth {
        didSet {
            if sidebarWidth == foldTarget { endTravel() }
            needsLayout = true
        }
    }

    /// What a fold asked for: the width it starts from, the width it ends at and for how long.
    private struct Fold: Equatable {
        let from: CGFloat
        let to: CGFloat
        let duration: TimeInterval
    }

    /// The fold's source of frames: the display's own.
    private let foldLink = DisplayFoldLink()

    /// A fold in flight: what it was asked for and the link's timestamps. `start` is the timestamp of the first
    /// call of the link after the flip and `last` the latest one that moved the width; both are nil until that
    /// first call, which only records them.
    private struct Travel {
        let fold: Fold
        var start: CFTimeInterval?
        var last: CFTimeInterval?
    }

    private var travel: Travel?

    /// The width a fold in flight is travelling to, nil when none is.
    private var foldTarget: CGFloat? { travel?.fold.to }

    private var expandedSidebarWidth = ShellGeometry.defaultSidebarWidth
    private var hidesResizeHandle: Bool { foldTarget != nil || ShellGeometry.isRail(sidebarWidth: sidebarWidth) }

    /// Carries the edge, the radius and the shadow; never masks.
    private let card = NSView()

    /// Masks at the card's radius; holds the material and pane.
    private let clip = NSView()
    private let cardGround = NSVisualEffectView()

    private let sidebar: NSView
    private let pane: NSView
    private let resizeHandle = SidebarResizeHandle()
    private var draggedSidebarWidth: CGFloat?
    var didResizeSidebar: ((CGFloat) -> Void)?
    var windowCornerDidChange: ((CGFloat) -> Void)?
    var sidebarExpandedWidthDidChange: ((CGFloat) -> Void)?
    private var reportedExpandedWidth: CGFloat?

    /// The card's page area in window coordinates, for the window to place presses on the header row.
    var paneFrameInWindow: NSRect { pane.convert(pane.bounds, to: nil) }

    /// The full-bleed system ground follows the window's activity, not the toolbar style.
    private let ground = NSVisualEffectView()
    private let buttons = ShellWindowButtons()
    /// The card's radius as last applied.
    private var applied: CGFloat?
    private var reportedWindowRadius: CGFloat?
    private var journal = WindowCorner.Journal()

    /// The window the journal was started for. Weak, so a freed window cannot be
    /// mistaken for a new one that reuses its address: a view taken out and put
    /// back into the same window keeps its journal and its bound, and only a
    /// different window starts a new one.
    private weak var journalWindow: NSWindow?
    private let system = ProcessInfo.processInfo.operatingSystemVersion
    private let readsWindowCorner: Bool
    private var hasCornerOverride = false
    private var cardInset = ShellGeometry.inset

    /// Whether the corner is the token's (macOS 27 and later) and not read.
    private var cornerIsTheToken: Bool { system.majorVersion >= 27 && !readsWindowCorner && !hasCornerOverride }

    override var isFlipped: Bool { true }

    /// The views are held for as long as this view lives.
    init(sidebar: NSView, pane: NSView, readsWindowCorner: Bool = false) {
        self.sidebar = sidebar
        self.pane = pane
        self.readsWindowCorner = readsWindowCorner
        super.init(frame: .zero)

        ground.material = .sidebar
        ground.blendingMode = .behindWindow
        ground.state = .followsWindowActiveState
        addSubview(ground)
        addSubview(sidebar)

        card.wantsLayer = true
        card.layer?.cornerCurve = .continuous
        card.layer?.masksToBounds = false
        // Keep the shadow outside the clip.
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.12)
        shadow.shadowBlurRadius = 6
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        card.shadow = shadow
        addSubview(card)
        addSubview(resizeHandle)
        addSubview(buttons.capsule)
        resizeHandle.readWidth = { [weak sidebar] in sidebar?.frame.width ?? ShellGeometry.defaultSidebarWidth }
        resizeHandle.drag = { [weak self] start, proposed, finished in
            guard let self, !self.hidesResizeHandle else { return }
            let width = proposed.clamped(to: ShellGeometry.sidebarWidthRange.lowerBound...self.maximumSidebarWidth,
                                         whenNotANumber: start)
            self.draggedSidebarWidth = finished ? nil : width
            if finished, width != start {
                self.expandedSidebarWidth = width
                self.sidebarWidth = width
                self.didResizeSidebar?(width)
            }
            self.needsLayout = true
        }

        clip.wantsLayer = true
        clip.layer?.cornerCurve = .continuous
        // Said outright: AppKit turns masking on by itself only once a radius
        // above 0 is set, and until then the clip would be square.
        clip.layer?.masksToBounds = true
        card.addSubview(clip)
        // The opaque window material lets AppKit apply Desktop Tinting in Dark Mode.
        // Keep it behind the host, not around it, so the page does not inherit vibrancy.
        cardGround.material = .windowBackground
        cardGround.blendingMode = .behindWindow
        cardGround.state = .followsWindowActiveState
        clip.addSubview(cardGround)
        clip.addSubview(pane)

        if system.majorVersion >= 27 { apply(windowRadius: HelmRadius.window) }
        resolveEdge()
    }

    required init?(coder: NSCoder) { fatalError("ShellContentView is built in code") }

    // MARK: - edge

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        resolveEdge()
    }

    private func resolveEdge() {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        effectiveAppearance.performAsCurrentDrawingAppearance {
            card.layer?.borderColor = dark ? NSColor.separatorColor.cgColor : nil
        }
        // A nil border color falls back to black unless the width is also zero.
        card.layer?.borderWidth = dark ? 1 / (window?.backingScaleFactor ?? 1) : 0
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        resolveEdge()
    }

    // MARK: - the corner

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        draggedSidebarWidth = nil
        resolveEdge()
        buttons.attach(to: window)
        if let foldTarget { fold(to: foldTarget, animated: false) }
        if let window, window !== journalWindow {
            journal = WindowCorner.Journal()
            journalWindow = window
        }
        needsLayout = true
    }

    /// Sets the card's and the clip's radius, only when it differs from the one applied. It writes no line:
    /// the journal is written in `layout()`, after this, and only for a view that has a window, so a layout
    /// in a window writes once per change, up to `WindowCorner.Journal.cap` lines.
    private func apply(windowRadius: CGFloat) {
        if reportedWindowRadius != windowRadius, let windowCornerDidChange {
            reportedWindowRadius = windowRadius
            windowCornerDidChange(windowRadius)
        }
        let radius = ShellGeometry.cardRadius(windowRadius: windowRadius, inset: cardInset)
        guard radius != applied else { return }
        applied = radius
        card.layer?.cornerRadius = radius
        clip.layer?.cornerRadius = radius
    }

    // MARK: - the fold

    /// **Brings the sidebar to `width`: one travel of the width along `HelmMotion.sidebarFoldProgress(at:)` for
    /// `HelmMotion.sidebarFoldDuration` when `animated`, the width standing is finite and differs from `width`, and
    /// Reduce Motion is off; a cut otherwise.** Returns whether a travel was started. It writes no frame. A cut is
    /// a plain write and ends a travel in flight, so a call of the link already on its way finds nothing to move.
    /// A `width` that is not finite is a caller's defect and is refused whole (nothing written, false).
    @discardableResult
    func fold(to width: CGFloat, animated: Bool) -> Bool {
        guard width.isFinite else { return false }
        if !ShellGeometry.isRail(sidebarWidth: width) { expandedSidebarWidth = width }
        draggedSidebarWidth = nil
        guard animated, sidebarWidth.isFinite, sidebarWidth != width,
              HelmMotion.moves(reduceMotion: HelmMotion.reduceMotion) else {
            endTravel()
            sidebarWidth = width
            return false
        }
        let fold = Fold(from: sidebarWidth, to: width, duration: HelmMotion.sidebarFoldDuration)
        travel = Travel(fold: fold)
        needsLayout = true
        foldLink.start(on: self) { [weak self] timestamp in self?.tick(timestamp) }
        return true
    }

    /// Clears the travel in flight, if any, and stops the link. A second fold in flight replaces the travel in
    /// `fold(to:animated:)`, and the link's `start` stops the earlier calls.
    private func endTravel() {
        travel = nil
        foldLink.stop()
    }

    /// One call of the link: a plain write of `sidebarWidth` and nothing else. The first call only records
    /// where the clock stands, so the progress is measured from the link's own first timestamp and never from
    /// a time read before the link ran. A timestamp that is not finite, one below the last, and one that
    /// carries the time to the end of the fold land on the target by one write, which ends the travel.
    private func tick(_ timestamp: CFTimeInterval) {
        guard let travel else { return }
        let fold = travel.fold
        guard timestamp.isFinite else { sidebarWidth = fold.to; return }
        guard let start = travel.start, let last = travel.last else {
            self.travel?.start = timestamp
            self.travel?.last = timestamp
            return
        }
        let fraction = (timestamp - start) / fold.duration
        guard timestamp >= last, fraction < 1 else { sidebarWidth = fold.to; return }
        self.travel?.last = timestamp
        sidebarWidth = fold.from + (fold.to - fold.from) * CGFloat(HelmMotion.sidebarFoldProgress(at: fraction))
    }

    // MARK: - layout

    private var maximumSidebarWidth: CGFloat {
        ShellGeometry.maximumSidebarWidth(in: bounds.width)
    }

    func setCardInset(_ inset: CGFloat, hasCornerOverride: Bool = false) {
        cardInset = inset
        self.hasCornerOverride = hasCornerOverride
        // The window corner can change even when the inset has not.
        needsLayout = true
    }

    override func layout() {
        super.layout()

        ground.frame = bounds

        let visibleWidth = min(draggedSidebarWidth ?? sidebarWidth, maximumSidebarWidth)
        let expanded = draggedSidebarWidth ?? min(expandedSidebarWidth, maximumSidebarWidth)
        let amount = ShellGeometry.capsuleFoldAmount(sidebarWidth: visibleWidth, expandedWidth: expanded)
        if expanded != reportedExpandedWidth, let sidebarExpandedWidthDidChange {
            reportedExpandedWidth = expanded
            sidebarExpandedWidthDidChange(expanded)
        }
        let frame = ShellGeometry.cardFrame(in: bounds.size, sidebarWidth: visibleWidth, inset: cardInset)
        card.frame = frame
        clip.frame = card.bounds
        cardGround.frame = clip.bounds
        pane.frame = clip.bounds
        sidebar.frame = CGRect(x: 0, y: 0, width: max(frame.minX, 0), height: bounds.height)
        let handleSize = SidebarResizeHandle.hoverSize
        resizeHandle.frame = CGRect(x: frame.minX - handleSize.width / 2,
                                    y: bounds.midY - handleSize.height / 2,
                                    width: handleSize.width, height: handleSize.height)
        resizeHandle.isHidden = hidesResizeHandle
        if hidesResizeHandle { resizeHandle.reset() }
        buttons.place(foldAmount: amount)

        if cornerIsTheToken {
            apply(windowRadius: HelmRadius.window)
            return
        }
        let corner = WindowCorner.read(from: window, systemMajor: system.majorVersion)
        let radius = corner.rung == .none && system.majorVersion >= 27 ? HelmRadius.window : corner.radius
        apply(windowRadius: radius)
        if system.majorVersion < 27 { writeLine(corner) }
    }

    /// Hands the window's activity to the buttons' capsule, whose dots are coloured only while it is active
    /// and the system's tint is not Graphite.
    func setWindowAppearsActive(_ active: Bool) {
        buttons.setWindowAppearsActive(active)
    }

    private func writeLine(_ corner: WindowCorner) {
        guard let window else { return }
        let system = system
        guard let line = journal.line(for: corner, {
            WindowCorner.logLine(corner, window: window,
                                 override: UserDefaults.standard.object(forKey: WindowCorner.overrideKey),
                                 system: system, inset: cardInset)
        }) else { return }
        switch corner.rung {
        case .windowSelector: HelmLog.shared.info(WindowCorner.logCategory, line)
        case .guess, .none: HelmLog.shared.warn(WindowCorner.logCategory, line)
        }
    }
}
