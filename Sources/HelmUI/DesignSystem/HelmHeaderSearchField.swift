import AppKit
import SwiftUI

struct HelmHeaderSearchField: NSViewRepresentable {
    let search: HelmHeaderQuery
    let focusRequest: UUID?
    let find: () -> Void
    let beginEditing: () -> Void
    let dismiss: (() -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator(search) }

    func makeNSView(context: Context) -> CapsuleSearchField {
        let field = CapsuleSearchField()
        field.sendsWholeSearchString = true
        field.cell?.sendsActionOnEndEditing = false
        field.recentsAutosaveName = nil
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.submitted(_:))
        field.setAccessibilityLabel(HelmA11y.searchField)
        let shortcut = context.coordinator.shortcut
        shortcut.watch(field, dismissesOutside: true)
        field.willResize = { [weak shortcut] in shortcut?.invalidateDismissal() }
        return field
    }

    static func dismantleNSView(_ field: CapsuleSearchField, coordinator: Coordinator) {
        coordinator.shortcut.stop()
    }

    func updateNSView(_ field: CapsuleSearchField, context: Context) {
        let coordinator = context.coordinator
        // The newest declaration each time: the closures a page hands up are cut from the page's state of this body.
        coordinator.search = search
        coordinator.dismiss = dismiss
        coordinator.shortcut.find = find
        coordinator.shortcut.dismiss = { [weak coordinator, weak field] in
            guard let field else { return }
            coordinator?.endEditing(in: field)
        }
        field.didFocus = { [weak field, weak coordinator] in
            guard let coordinator else { return }
            coordinator.shortcut.invalidateDismissal()
            coordinator.shortcut.afterEvent { [weak field] in
                guard let field, field.window != nil, field.currentEditor() != nil else { return }
                beginEditing()
            }
        }
        field.placeholderString = search.prompt
        field.setAccessibilityLabel(HelmA11y.searchField)

        // Not while it is being typed in: the field editor holds what the person has written, and the
        // binding catches up a keystroke later.
        if field.currentEditor() == nil, field.stringValue != search.text.wrappedValue {
            field.stringValue = search.text.wrappedValue
        }
        field.focusRequest = focusRequest
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: CapsuleSearchField, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? HelmHeaderSearch.width, height: HelmHeaderActions.side)
    }

    @MainActor final class Coordinator: NSObject, NSSearchFieldDelegate {
        var search: HelmHeaderQuery
        var dismiss: (() -> Void)?
        let shortcut = HelmHeaderSearchAnchor.Monitor()

        init(_ search: HelmHeaderQuery) { self.search = search }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSSearchField else { return }
            search.text.wrappedValue = field.stringValue
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            guard let field = obj.object as? NSSearchField,
                  !shortcut.tracksOutsidePress else { return }
            // Tab or another responder takes focus. Do not reflow during the responder change.
            shortcut.afterEvent { [weak self, weak field] in
                guard let field, field.window != nil, !field.inLiveResize, field.currentEditor() == nil else { return }
                self?.dismiss?()
            }
        }

        /// Escape collapses an empty field. With a query, let the search field clear it first.
        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard dismiss != nil, commandSelector == #selector(NSResponder.cancelOperation(_:)),
                  textView.string.isEmpty else { return false }
            return endEditing(in: control)
        }

        @discardableResult
        func endEditing(in field: NSControl) -> Bool {
            guard let dismiss else { return false }
            // With the wide-field preference, dismissing can leave the same view mounted.
            if field.currentEditor() != nil, field.window?.makeFirstResponder(nil) != true { return false }
            shortcut.invalidateDismissal()
            dismiss()
            return true
        }

        /// The field's action: a Return, or the clear button pressed with no editor (VoiceOver's press reaches
        /// it as a click). Empty text submits nothing.
        @objc func submitted(_ sender: NSSearchField) {
            search.text.wrappedValue = sender.stringValue
            guard !sender.stringValue.isEmpty else { return }
            search.onSubmit?()
        }
    }
}

/// The compact button handles ⌘F before the field exists. The field takes over the shortcut once mounted.
struct HelmHeaderSearchAnchor: NSViewRepresentable {
    let find: () -> Void

    func makeCoordinator() -> Monitor { Monitor() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.watch(view)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.find = find
    }

    static func dismantleNSView(_ view: NSView, coordinator: Monitor) { coordinator.stop() }

    @MainActor final class Monitor {
        /// The F key by position (kVK_ANSI_F), independent of the keyboard layout.
        private static let fKey: UInt16 = 3
        var find: (() -> Void)?
        var dismiss: (() -> Void)?
        private let registration = Registration()
        private var outsidePressFrame: CGRect?
        private var interaction = 0
        var tracksOutsidePress: Bool { outsidePressFrame != nil }

        func watch(_ view: NSView, dismissesOutside: Bool = false) {
            stop()
            let mask: NSEvent.EventTypeMask = dismissesOutside
                ? [.keyDown, .leftMouseDown, .leftMouseDragged, .leftMouseUp] : .keyDown
            registration.token = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self, weak view] event in
                let press = Press(event: event)
                return MainActor.assumeIsolated {
                    guard let self, let view, let window = view.window else { return false }
                    let event = press.event
                    if event.type == .leftMouseDown || event.type == .leftMouseDragged {
                        self.outsidePressFrame = nil
                        if event.type == .leftMouseDown, event.window === window, !view.inLiveResize,
                           Self.isOutsideEditor(event, in: window, view: view) {
                            self.outsidePressFrame = window.frame
                        }
                        return false
                    }
                    if event.type == .leftMouseUp {
                        defer { self.outsidePressFrame = nil }
                        // AppKit can consume drags in its window tracking loop without calling the monitor.
                        if self.outsidePressFrame == window.frame, event.window === window, !view.inLiveResize,
                           Self.isOutsideEditor(event, in: window, view: view) {
                            // Let the clicked control finish before collapsing search moves it.
                            self.afterEvent { [weak self, weak view, weak window] in
                                guard let view, let window, view.window === window else { return }
                                self?.dismiss?()
                            }
                        }
                        return false
                    }
                    guard event.window === window, window.isKeyWindow, event.keyCode == Self.fKey,
                          event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
                          let find = self.find else { return false }
                    self.invalidateDismissal()
                    find()
                    return true
                } ? nil : event
            }
        }

        private static func isOutsideEditor(_ event: NSEvent, in window: NSWindow, view: NSView) -> Bool {
            // An event addressed to this window can still land outside its frame, e.g. an activation press.
            let point = event.locationInWindow
            return window.frame.contains(window.convertPoint(toScreen: point)) &&
                !view.bounds.contains(view.convert(point, from: nil))
        }

        func stop() {
            if let token = registration.token { NSEvent.removeMonitor(token) }
            registration.token = nil
            invalidateDismissal()
        }

        func invalidateDismissal() {
            interaction &+= 1
            outsidePressFrame = nil
        }

        func afterEvent(_ perform: @escaping @MainActor () -> Void) {
            let interaction = self.interaction
            DispatchQueue.main.async { [weak self] in
                guard self?.interaction == interaction else { return }
                perform()
            }
        }

        /// Own the token outside the actor-isolated coordinator so deinit can also remove it.
        private final class Registration {
            var token: Any?
            deinit { if let token { NSEvent.removeMonitor(token) } }
        }

        /// AppKit calls a local monitor on the main thread.
        private struct Press: @unchecked Sendable { let event: NSEvent }
    }
}

/// The field of the capsule: no bezel and no background, the capsule behind it is the surface.
final class CapsuleSearchField: NSSearchField {
    var focusRequest: UUID? {
        didSet { focusWhenMounted() }
    }
    var didFocus: (() -> Void)?
    var willResize: (() -> Void)?
    private var servedFocusRequest: UUID?

    override class var cellClass: AnyClass? {
        get { CapsuleSearchFieldCell.self }
        set {}
    }

    init() {
        super.init(frame: .zero)
        isBezeled = false
        isBordered = false
        drawsBackground = false
        focusRingType = .exterior
    }

    required init?(coder: NSCoder) { fatalError("CapsuleSearchField is built in code") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        focusWhenMounted()
    }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        didFocus?()
        return true
    }

    override func viewWillStartLiveResize() {
        super.viewWillStartLiveResize()
        willResize?()
    }

    private func focusWhenMounted() {
        guard let window, let focusRequest, focusRequest != servedFocusRequest else { return }
        // SwiftUI may mount the field before attaching it to a window. Wait for the attachment and leave the
        // layout pass before taking focus; if it closed in the meantime, do not focus the detached field.
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window, self.window === window,
                  self.focusRequest == focusRequest, focusRequest != self.servedFocusRequest else { return }
            self.servedFocusRequest = focusRequest
            self.focusSearch()
        }
    }

    private func focusSearch() {
        if currentEditor() == nil { window?.makeFirstResponder(self) }
        currentEditor()?.selectAll(nil)
    }
}

/// The cell of that field: the glyph, the text and the clear button stand inside the capsule's round ends, and the
/// focus ring follows the capsule's outline (radius half the height) instead of the cell's rectangle.
private final class CapsuleSearchFieldCell: NSSearchFieldCell {
    private static let inset: CGFloat = 8
    /// What the text keeps clear of the glyph, on top of the glyph's own width.
    private static let glyphToText: CGFloat = 6

    override func searchButtonRect(forBounds rect: NSRect) -> NSRect {
        super.searchButtonRect(forBounds: rect.insetBy(dx: Self.inset, dy: 0))
    }

    /// The text's rect: inside the round ends, `glyphToText` further from the glyph, and as high as one line of the
    /// field's font, centred in the capsule (an unbezeled cell draws from the top of its rect). The editor and the
    /// drawing both take their rect from here.
    override func searchTextRect(forBounds rect: NSRect) -> NSRect {
        var text = super.searchTextRect(forBounds: rect.insetBy(dx: Self.inset, dy: 0))
        text.origin.x += Self.glyphToText
        text.size.width = max(0, text.width - Self.glyphToText)
        let line = ceil(NSLayoutManager().defaultLineHeight(for: font ?? .systemFont(ofSize: NSFont.systemFontSize)))
        if line < text.height {
            text.origin.y += ((text.height - line) / 2).rounded()
            text.size.height = line
        }
        return text
    }

    override func cancelButtonRect(forBounds rect: NSRect) -> NSRect {
        super.cancelButtonRect(forBounds: rect.insetBy(dx: Self.inset, dy: 0))
    }

    override func drawingRect(forBounds rect: NSRect) -> NSRect { searchTextRect(forBounds: rect) }

    override func edit(withFrame rect: NSRect, in controlView: NSView, editor textObj: NSText, delegate: Any?,
                       event: NSEvent?) {
        super.edit(withFrame: searchTextRect(forBounds: rect), in: controlView, editor: textObj, delegate: delegate,
                   event: event)
    }

    override func select(withFrame rect: NSRect, in controlView: NSView, editor textObj: NSText, delegate: Any?,
                         start selStart: Int, length selLength: Int) {
        super.select(withFrame: searchTextRect(forBounds: rect), in: controlView, editor: textObj, delegate: delegate,
                     start: selStart, length: selLength)
    }

    override func drawFocusRingMask(withFrame cellFrame: NSRect, in controlView: NSView) {
        let radius = cellFrame.height / 2
        NSBezierPath(roundedRect: cellFrame, xRadius: radius, yRadius: radius).fill()
    }
}
