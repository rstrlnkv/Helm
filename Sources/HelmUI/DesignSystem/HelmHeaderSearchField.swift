import AppKit
import SwiftUI

struct HelmHeaderSearchField: NSViewRepresentable {
    let search: HelmHeaderQuery
    let focusRequest: Int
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
        context.coordinator.shortcut.watch(field, dismissesOutside: true)
        context.coordinator.shortcut.find = { [weak field] in field?.focusSearch() }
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
        coordinator.shortcut.dismiss = dismiss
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

        /// Escape collapses an empty field. With a query, let the search field clear it first.
        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard let dismiss, commandSelector == #selector(NSResponder.cancelOperation(_:)),
                  textView.string.isEmpty else { return false }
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

        func watch(_ view: NSView, dismissesOutside: Bool = false) {
            stop()
            let mask: NSEvent.EventTypeMask = dismissesOutside ? [.keyDown, .leftMouseUp] : .keyDown
            registration.token = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self, weak view] event in
                let press = Press(event: event)
                return MainActor.assumeIsolated {
                    guard let self, let view, let window = view.window, press.event.window === window else { return false }
                    let event = press.event
                    if event.type == .leftMouseUp {
                        if !view.bounds.contains(view.convert(event.locationInWindow, from: nil)) {
                            // Let the clicked control finish before collapsing search moves it.
                            DispatchQueue.main.async { [weak self] in self?.dismiss?() }
                        }
                        return false
                    }
                    guard window.isKeyWindow, event.keyCode == Self.fKey,
                          event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
                          let find = self.find else { return false }
                    find()
                    return true
                } ? nil : event
            }
        }

        func stop() {
            if let token = registration.token { NSEvent.removeMonitor(token) }
            registration.token = nil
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
    var focusRequest = 0 {
        didSet { focusWhenMounted() }
    }
    private var servedFocusRequest = 0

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

    private func focusWhenMounted() {
        guard let window, focusRequest != 0, focusRequest != servedFocusRequest else { return }
        // SwiftUI may mount the field before attaching it to a window. Wait for the attachment and leave the
        // layout pass before taking focus; if it closed in the meantime, do not focus the detached field.
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window, self.window === window,
                  self.focusRequest != 0, self.focusRequest != self.servedFocusRequest else { return }
            self.servedFocusRequest = self.focusRequest
            self.focusSearch()
        }
    }

    func focusSearch() {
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
