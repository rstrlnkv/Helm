import AppKit
import CoreGraphics
import Foundation
import HelmRuntime
import HelmTestSupport
@testable import HelmUI
import ImageIO
import SwiftUI
import XCTest
@testable import Module_Screenshots_Engine
@testable import Module_Screenshots_UI

/// **«Edit» opens the palette on the finished picture, never on the screen under it, and «Done» replaces the file that
/// shot wrote.** The controller is driven as the running app drives it, with the overlay built and never ordered in:
/// a shot is handed off through the real session and the real folder writer, the thumbnail's own Edit is pressed, the
/// overlay is worked by hand, and what is read afterwards is the folder, the Trash (a folder of the test's own), the
/// board and what the thumbnail says. The ground behind the picture is RED, so that a file that carries any of the
/// screen shows it.
///
/// Total failure of the subject prints: a file with the screen's ground in it, an editor
/// opened on a file that is not the shot's, a second Done that replaces twice, a thumbnail that offers an Edit it could not
/// keep, or a replacement that the person is not told of.
///
/// Mutant, red here: the overlay of an edit is built with `picture: nil`.
@MainActor
final class TheEditOpensOnThePictureNotTheScreenTests: XCTestCase {

    private typealias Board = CountingBoard

    private typealias Shutter = CountingShutter

    private struct Scene {
        let controller: CaptureController
        let toast: ShotToast
        let board: Board
        let trash: AsideTrash
        let shutter: Shutter
        let capture: FakeScreen
        let box: PileScene.Box
        let store: NamespacedStore
        let desktop: URL
        let frames: [FrozenDisplay]
        /// The display the editor's picture stands on: the one under the pointer (`CaptureController`), which on a Mac with
        /// two screens is wherever the person's pointer is, so it is asked of the overlay and never assumed to be the first.
        @MainActor func display(of overlay: CaptureOverlay) -> DisplayID { frames.map(\.id).first { overlay.chrome(on: $0) != nil } ?? frames[0].id }
        /// How many displays hold the editor's palette: one.
        @MainActor func palettes(of overlay: CaptureOverlay) -> Int { frames.filter { overlay.chrome(on: $0.id) != nil }.count }
    }

    private let clock = StepClock()

    override func tearDown() async throws {
        AppLanguage.override = nil
        clock.finish()
        try await super.tearDown()
    }

    private func scene(target: SaveTarget = .desktop, thumbnail: Bool = true) throws -> Scene {
        let board = Board(), shutter = Shutter()
        let p = try PileScene(self, name: "edit-ui", target: target, thumbnail: thumbnail, pasteboard: board, shutter: shutter, clock: clock)
        return Scene(controller: p.controller, toast: p.toast, board: board, trash: p.trash, shutter: shutter, capture: p.capture, box: p.box,
                     store: p.store, desktop: p.desktop, frames: p.frames)
    }

    // MARK: Helpers

    private func take(_ s: Scene, width: Int = 1200, height: Int = 700) async throws -> WrittenShot {
        await s.controller.handOff(try ShotToastRig.picture(width: width, height: height))
        let shot = try XCTUnwrap(s.toast.model.editSource?.shot, "nothing to edit after a saved shot")
        let written = try XCTUnwrap(image(shot.url), "the shot's file is no picture")
        let read = rgb(written, 3, 3)
        picture = (read.0, read.1, read.2)
        XCTAssertGreaterThan(picture.blue, 150, "the control: the picture is bluish, which neither the red ground nor a blank frame is")
        XCTAssertLessThan(picture.red, 120)
        return shot
    }

    private func openEditor(_ s: Scene, count: Int = 1) async throws -> CaptureOverlay {
        s.toast.model.edit()
        await waitUntil("the editor opened") { s.box.count == count }
        let overlay = try XCTUnwrap(s.box.overlay)
        XCTAssertEqual(s.palettes(of: overlay), 1, "the palette is not up round the picture, on one display")
        return overlay
    }

    private func finish(_ s: Scene, _ overlay: CaptureOverlay, _ exit: EditorExit = .confirm) async {
        overlay.perform(.exit(exit))
        await waitUntil("the edit was delivered") { !s.controller.isBusy }
    }

    private func draw(_ overlay: CaptureOverlay, on display: DisplayID, from: CGPoint = CGPoint(x: 300, y: 300), to: CGPoint = CGPoint(x: 500, y: 450)) {
        overlay.perform(.tool(.rectangle))
        OverlayRig.drag(overlay, on: display, from: from, to: to)
    }


    private func image(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// A pixel in the image's own colour space: reading it in another converts it.
    private func rgb(_ image: CGImage, _ x: Int, _ y: Int) -> (Int, Int, Int) {
        let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: image.colorSpace ?? CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: -x, y: y - image.height + 1, width: image.width, height: image.height))
        let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
        return (Int(bytes[0]), Int(bytes[1]), Int(bytes[2]))
    }

    /// What the shot's own file holds as its picture, read before any edit: the colour a pixel of the picture has once the
    /// file has been through the encoder, which is what the edited file is compared with.
    private var picture = (red: 0, green: 0, blue: 0)

    private func isPicture(_ colour: (Int, Int, Int), tolerance: Int = 5) -> Bool {
        abs(colour.0 - picture.red) <= tolerance && abs(colour.1 - picture.green) <= tolerance && abs(colour.2 - picture.blue) <= tolerance
    }

    private func refusal(_ s: Scene) -> (title: String, body: String, offersSettings: Bool)? {
        if case .refusal(let title, let body, let offers)? = s.toast.model.content { (title, body, offers) } else { nil }
    }

    // MARK: Done replaces the file, at the picture's own size, with nothing of the screen in it

    func testDoneReplacesTheFileAtThePicturesOwnSizeWithMarksWhereTheyWereDrawnAndNothingOfTheScreen() async throws {
        let s = try scene()
        let original = try await take(s)
        let name = original.url.lastPathComponent
        XCTAssertEqual(s.shutter.plays, 1)
        let freezesBefore = s.capture.freezes

        let overlay = try await openEditor(s)
        // One shot in the window: it is the shot that left, and the window with it (from a group only that one leaves:
        // `TheEditFromTheRowReplacesThatShotTests`).
        XCTAssertNil(s.toast.model.content, "the thumbnail stayed up under the editor")
        XCTAssertTrue(s.toast.model.shots.isEmpty, "the shot that is in the editor is still on the list")
        XCTAssertEqual(s.capture.freezes, freezesBefore + 1, "the editor takes a fresh freeze of the screen, once")
        draw(overlay, on: s.display(of: overlay))
        await finish(s, overlay)

        XCTAssertEqual(s.trash.moved, [original.url])
        XCTAssertEqual(PileScene.names(s.desktop), [name], "one file in the folder, and it is the original's name")
        let file = try XCTUnwrap(image(original.url))
        XCTAssertEqual(file.width, 1200, "a picture reduced to fit the screen was saved at the screen's size")
        XCTAssertEqual(file.height, 700)
        for (x, y) in [(0, 0), (1199, 0), (0, 699), (1199, 699), (600, 5), (5, 350), (1190, 350), (600, 690)] {
            let colour = rgb(file, x, y)
            XCTAssertTrue(isPicture(colour), "pixel (\(x), \(y)) is \(colour): the screen's ground or nothing is in the file, not the picture")
        }
        // The overlay kept 24 points clear at the sides and 106 above and below (`PictureOnScreen.margin`: the palette's 76, the gap 14 and the margin 16), so the 1200×700 picture
        // is reduced to 952 points across and stands 555 high, 122 points down (800 − 555 over two, rounded down), 1200 / 952 = 1.2605
        // pixels of it to a point: the top edge of the rectangle drawn at y = 300 is at row (300 − 122) × 1.2605 = 224.4 of the
        // file, between x = 360 and 600. The numbers are written out
        // here and not read from the placement, so that a placement that moved would fail this and not follow it.
        let ink = (150..<320).filter { !isPicture(rgb(file, 480, $0), tolerance: 40) }
        XCTAssertFalse(ink.isEmpty, "the rectangle is not in the file at column 480")
        let top = ink.filter { $0 < 280 }
        XCTAssertEqual(Double(top.reduce(0, +)) / Double(max(top.count, 1)), 224.4, accuracy: 4, "the top edge is not where it was drawn: \(top)")
        XCTAssertTrue(isPicture(rgb(file, 480, 300)), "the inside of the rectangle was drawn over")
        XCTAssertTrue(isPicture(rgb(file, 480, 100)))

        XCTAssertEqual(s.shutter.plays, 1, "an edit played the shutter")
        XCTAssertEqual(s.board.copies, 2, "Return copies the edit as it copies a shot")
        guard case .picture(_, let caption, let shown)? = s.toast.model.content else { return XCTFail("\(String(describing: s.toast.model.content))") }
        XCTAssertEqual(caption, ScStr.replaced)
        XCTAssertEqual(shown, original.url)
        XCTAssertEqual(s.toast.model.current?.reading, FileShotWriter().reading(of: original.url), "the thumbnail holds the file as it is now")
        XCTAssertNotEqual(s.toast.model.current?.reading, original.reading)
        XCTAssertFalse(s.controller.isBusy)
    }

    func testDoneWithNoMarkCopiesWithoutReplacingTheOriginal() async throws {
        let s = try scene()
        let original = try await take(s, width: 400, height: 300)
        let before = try Data(contentsOf: original.url)
        let overlay = try await openEditor(s)
        await finish(s, overlay)
        XCTAssertEqual(s.board.copies, 2)
        XCTAssertEqual(s.trash.asked, [])
        XCTAssertEqual(try Data(contentsOf: original.url), before)
        XCTAssertEqual(FileShotWriter().reading(of: original.url), original.reading)
        XCTAssertEqual(s.toast.model.editSource?.shot, original)
        XCTAssertEqual(PileScene.names(s.desktop), [original.url.lastPathComponent])
        let file = try XCTUnwrap(image(original.url))
        XCTAssertEqual(file.width, 400)
        XCTAssertEqual(file.height, 300)
        XCTAssertTrue(isPicture(rgb(file, 0, 0)))
        XCTAssertTrue(isPicture(rgb(file, 399, 299)))
    }

    func testSaveAfterUndoKeepsTheOriginalAndDoesNotCopy() async throws {
        let s = try scene()
        let original = try await take(s)
        let overlay = try await openEditor(s)
        draw(overlay, on: s.display(of: overlay))
        XCTAssertFalse(overlay.editedLayers.isEmpty)
        overlay.perform(.undo)
        XCTAssertTrue(overlay.editedLayers.isEmpty)
        await finish(s, overlay, .save)
        XCTAssertEqual(s.board.copies, 1)
        XCTAssertTrue(s.trash.asked.isEmpty)
        XCTAssertEqual(FileShotWriter().reading(of: original.url), original.reading)
        XCTAssertEqual(s.toast.model.editSource?.shot, original)
    }

    func testShareAsksForTheUnchangedShotWithoutReplacingIt() async throws {
        let s = try scene()
        let original = try await take(s)
        let overlay = try await openEditor(s)
        await finish(s, overlay, .share)
        XCTAssertTrue(s.toast.wantsShare, "the picker request waits for the windowless rig's anchor")
        XCTAssertEqual(s.toast.shareItems()?.first as? URL, original.url)
        XCTAssertTrue(s.trash.asked.isEmpty)
        XCTAssertEqual(FileShotWriter().reading(of: original.url), original.reading)
        XCTAssertEqual(PileScene.names(s.desktop), [original.url.lastPathComponent])
        try Data("unrelated file".utf8).write(to: original.url, options: .atomic)
        XCTAssertNil(s.toast.shareItems(), "the delayed picker must not share a different file")
    }

    func testRemovingTheShotWaitingForShareDoesNotShareItsNeighbour() async throws {
        let s = try scene()
        let neighbour = try await take(s)
        _ = try await take(s)
        let overlay = try await openEditor(s)
        await finish(s, overlay, .share)
        XCTAssertTrue(s.toast.wantsShare)
        s.toast.remove(try XCTUnwrap(s.toast.model.current?.id))
        XCTAssertEqual(s.toast.model.current?.file, neighbour.url)
        XCTAssertFalse(s.toast.wantsShare)
    }

    private func assertRetainedMarks(_ image: CGImage, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(image.width, 1200, file: file, line: line)
        XCTAssertEqual(image.height, 700, file: file, line: line)
        XCTAssertTrue(isPicture(rgb(image, 0, 0)), file: file, line: line)
        XCTAssertTrue((150..<280).contains { !isPicture(rgb(image, 480, $0), tolerance: 40) },
                      "the retained picture lost the drawn rectangle", file: file, line: line)
    }

    func testARefusedCopyLeavesTheMarkedPictureAvailableForRetry() async throws {
        let s = try scene()
        let original = try await take(s)
        let overlay = try await openEditor(s)
        draw(overlay, on: s.display(of: overlay))
        XCTAssertFalse(overlay.editedLayers.isEmpty)
        s.board.accepts = false
        await finish(s, overlay, .copy)
        XCTAssertEqual(refusal(s)?.body, ScStr.refusal(.pasteboard))
        s.toast.close()
        let retained = try XCTUnwrap(s.toast.model.editSource?.held)
        assertRetainedMarks(retained)
        XCTAssertNil(s.toast.model.editSource?.shot)
        XCTAssertEqual(FileShotWriter().reading(of: original.url), original.reading)
        XCTAssertTrue(s.trash.asked.isEmpty)
        s.board.accepts = true
        s.toast.model.copy()
        await waitUntil("the retained edit copied") { s.board.copies == 2 }
    }

    /// ⌘C on an edit copies it and replaces nothing, and the thumbnail it leaves is a copy's: the picture held, no file.
    /// Editing THAT is the edit of a shot with no file, which saves a new one by the settings and moves nothing.
    func testCopyReplacesNothingAndTheThumbnailItLeavesIsACopysWithNoFileToReplace() async throws {
        let s = try scene()
        let original = try await take(s, width: 400, height: 300)
        XCTAssertEqual(s.board.copies, 1)
        var overlay = try await openEditor(s)
        draw(overlay, on: s.display(of: overlay))
        await finish(s, overlay, .copy)
        XCTAssertEqual(s.board.copies, 2)
        XCTAssertEqual(s.trash.asked, [], "⌘C moved the original")
        XCTAssertEqual(PileScene.names(s.desktop), [original.url.lastPathComponent])
        XCTAssertEqual(FileShotWriter().reading(of: original.url), original.reading, "⌘C touched the file")
        let after = try XCTUnwrap(s.toast.model.editSource, "the thumbnail after a copy offers no Edit: \(String(describing: s.toast.model.content))")
        XCTAssertNil(after.shot, "a copy's thumbnail holds the file of the shot it was made from")
        XCTAssertNotNil(after.held)

        overlay = try await openEditor(s, count: 2)
        await finish(s, overlay)
        XCTAssertEqual(s.trash.asked, [], "the edit of a copy replaced a file")
        XCTAssertEqual(PileScene.names(s.desktop).count, 2, "a new shot beside the original, which is as it was")
        XCTAssertEqual(FileShotWriter().reading(of: original.url), original.reading)
    }

    /// ⌘S replaces the file and copies nothing more.
    func testSaveReplacesAndCopiesNothing() async throws {
        let s = try scene()
        let original = try await take(s, width: 400, height: 300)
        let overlay = try await openEditor(s)
        draw(overlay, on: s.display(of: overlay))
        await finish(s, overlay, .save)
        XCTAssertEqual(s.board.copies, 1, "⌘S copied")
        XCTAssertEqual(s.trash.moved, [original.url])
        XCTAssertEqual(PileScene.names(s.desktop), [original.url.lastPathComponent])
    }

    // MARK: Escape

    func testDisconnectDuringEditingKeepsTheMarksWithoutExportingTheShot() async throws {
        let s = try scene()
        let original = try await take(s)
        let overlay = try await openEditor(s)
        draw(overlay, on: s.display(of: overlay))
        XCTAssertFalse(overlay.editedLayers.isEmpty)
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
        await waitUntil("the interrupted edit ended") { !s.controller.isBusy }
        XCTAssertFalse(overlay.isOpen)
        XCTAssertNotNil(refusal(s))
        s.toast.close()
        let retained = try XCTUnwrap(s.toast.model.editSource?.held)
        assertRetainedMarks(retained)
        XCTAssertEqual(s.board.copies, 1)
        XCTAssertEqual(s.trash.asked, [])
        XCTAssertEqual(FileShotWriter().reading(of: original.url), original.reading)
        XCTAssertEqual(PileScene.names(s.desktop), [original.url.lastPathComponent])
    }

    func testEscapeLeavesTheFileTheThumbnailGoneAndTheControllerFree() async throws {
        let s = try scene()
        let original = try await take(s)
        let overlay = try await openEditor(s)
        draw(overlay, on: s.display(of: overlay))
        // Esc drops the drawing, Esc again leaves.
        let esc = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                   characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53)!
        for _ in 0..<4 where s.controller.isBusy { overlay.keyDown(esc); await grace(0.02) }
        await waitUntil("the editor ended") { !s.controller.isBusy }
        XCTAssertEqual(s.trash.asked, [])
        XCTAssertEqual(PileScene.names(s.desktop), [original.url.lastPathComponent])
        XCTAssertEqual(FileShotWriter().reading(of: original.url), original.reading, "leaving the editor touched the file")
        XCTAssertNil(refusal(s), "leaving was told as a refusal")
        XCTAssertEqual(s.board.copies, 1)
    }

    // MARK: Refused at the opening

    func testAFileThatIsNotTheShotAnymoreOpensNoEditorAndSaysSo() async throws {
        for what in ["renamed", "deleted", "appended", "another file under the name"] {
            let s = try scene()
            let original = try await take(s, width: 400, height: 300)
            let freezes = s.capture.freezes
            switch what {
            case "renamed": try FileManager.default.moveItem(at: original.url, to: s.desktop.appendingPathComponent("mine.png"))
            case "deleted": try FileManager.default.removeItem(at: original.url)
            case "appended":
                let handle = try FileHandle(forWritingTo: original.url)
                try handle.seekToEnd(); try handle.write(contentsOf: Data([1])); try handle.close()
            default:
                let other = s.desktop.appendingPathComponent("other.tmp")
                try Data(contentsOf: original.url).write(to: other)
                XCTAssertEqual(rename(other.path, original.url.path), 0)
            }
            s.toast.model.edit()
            await waitUntil("\(what): the refusal was shown") { self.refusal(s) != nil }
            let said = try XCTUnwrap(refusal(s))
            XCTAssertEqual(said.title, ScStr.thumbnailLabel, what)
            XCTAssertEqual(said.body, ScStr.refusal(.notEditable), what)
            XCTAssertFalse(said.offersSettings, what)
            XCTAssertEqual(s.box.count, 0, "\(what): an editor opened on a file that is not the shot's")
            XCTAssertEqual(s.capture.freezes, freezes, "\(what): the screen was frozen for it")
            XCTAssertFalse(s.controller.isBusy, what)
            XCTAssertEqual(s.trash.asked, [], what)
        }
    }

    func testTheSentenceOfTheRefusalIsTranslatedInEveryLanguage() throws {
        AppLanguage.each { language in
            for reason in [CaptureRefusal.notEditable, .notReplaced(.changed), .notReplaced(.missing), .notReplaced(.trash(.noPermission)),
                           .notReplaced(.trash(.outOfScope)), .notReplaced(.trash(.systemRefused))] {
                XCTAssertFalse(ScStr.refusal(reason).isEmpty, "\(language) \(reason)")
            }
            XCTAssertFalse(ScStr.replaced.isEmpty, "\(language)")
            XCTAssertFalse(ScStr.edit.isEmpty, "\(language)")
            if language != .en {
                XCTAssertNotEqual(ScStr.refusal(.notEditable), "The screenshot was moved or changed after it was taken, so it cannot be edited here.", "\(language)")
                XCTAssertNotEqual(ScStr.replaced, "Replaced. The original is in the Trash.", "\(language)")
            }
        }
    }

    // MARK: Refused at Done

    func testAFileRenamedWhileTheEditorWasOpenIsNotReplacedAndTheEditIsSaved() async throws {
        let s = try scene()
        let original = try await take(s, width: 400, height: 300)
        let overlay = try await openEditor(s)
        try FileManager.default.moveItem(at: original.url, to: s.desktop.appendingPathComponent("mine.png"))
        await finish(s, overlay)
        let said = try XCTUnwrap(refusal(s), "no plaque: \(String(describing: s.toast.model.content))")
        XCTAssertEqual(said.body, ScStr.refusal(.notReplaced(.changed)))
        XCTAssertEqual(said.title, ScStr.thumbnailLabel)
        XCTAssertEqual(s.trash.asked, [])
        XCTAssertEqual(PileScene.names(s.desktop), ["mine.png", original.url.lastPathComponent].sorted())
        XCTAssertEqual(image(s.desktop.appendingPathComponent("mine.png")).map { rgb($0, 0, 0) }.map { isPicture($0) }, true, "the renamed original is the shot")
        XCTAssertFalse(s.controller.isBusy)
    }

    /// Empties the regions of this process's own address space that their owner has marked volatile (memory it has said
    /// it can do without) and no other: it walks this task's regions, asks each for its purgeable state, and sets
    /// EMPTY on those answering VOLATILE: a picture made lazily from the file's path would then need the file again.
    ///
    /// It allocates a purgeable region of its own, writes into it, marks it VOLATILE and asserts that the walk itself
    /// emptied it. Whether ImageIO or CoreGraphics leave a volatile region of theirs at this point depends on the
    /// system's caches, so the walk is proven to run and to empty by a region that is certain to be there; the system's
    /// own volatile regions, when present, are emptied by the same walk. The kernel itself may purge a volatile region
    /// before the walk reaches it; that attempt proves nothing and is made again with a fresh region, up to
    /// `attempts` times. The region proves the walk, not the editor: whether the editor's decoded picture is ever
    /// purgeable is the system's choice, and what the tests below prove is that the editor does not need a second
    /// read of the file whichever regions the system took back.
    private func emptyVolatileRegions(attempts: Int = 50) {
        let length = mach_vm_size_t(getpagesize()) * 4
        for _ in 0..<attempts {
            var own: mach_vm_address_t = 0
            guard mach_vm_allocate(mach_task_self_, &own, length, VM_FLAGS_ANYWHERE | VM_FLAGS_PURGABLE) == KERN_SUCCESS else {
                return XCTFail("no purgeable region could be allocated")
            }
            defer { mach_vm_deallocate(mach_task_self_, own, length) }
            UnsafeMutableRawPointer(bitPattern: UInt(own))?.storeBytes(of: 0x5A, as: UInt8.self)
            var volatile: Int32 = VM_PURGABLE_VOLATILE
            guard vm_purgable_control(mach_task_self_, vm_address_t(truncatingIfNeeded: own), VM_PURGABLE_SET_STATE, &volatile) == KERN_SUCCESS else {
                return XCTFail("the region could not be marked volatile")
            }
            if emptyEveryVolatileRegion(watching: own) { return }
        }
        XCTFail("the walk never emptied the test's own volatile region in \(attempts) attempts")
    }

    /// One walk; true when the region at `own` was found VOLATILE and set EMPTY by it.
    private func emptyEveryVolatileRegion(watching own: mach_vm_address_t) -> Bool {
        var ownEmptied = false
        var address: mach_vm_address_t = 0
        while true {
            var size: mach_vm_size_t = 0
            var info = vm_region_basic_info_data_64_t()
            var count = mach_msg_type_number_t(MemoryLayout<vm_region_basic_info_data_64_t>.size / MemoryLayout<Int32>.size)
            var object: mach_port_t = 0
            let found = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: Int32.self, capacity: Int(count)) {
                    mach_vm_region(mach_task_self_, &address, &size, VM_REGION_BASIC_INFO_64, $0, &count, &object)
                }
            }
            guard found == KERN_SUCCESS else { break }
            var state: Int32 = 0
            if vm_purgable_control(mach_task_self_, vm_address_t(truncatingIfNeeded: address), VM_PURGABLE_GET_STATE, &state) == KERN_SUCCESS,
               state & VM_PURGABLE_STATE_MASK == VM_PURGABLE_VOLATILE {
                var empty: Int32 = VM_PURGABLE_EMPTY
                if vm_purgable_control(mach_task_self_, vm_address_t(truncatingIfNeeded: address), VM_PURGABLE_SET_STATE, &empty) == KERN_SUCCESS,
                   address == own {
                    // Read back: the call's success is not the state it left.
                    var now: Int32 = 0
                    ownEmptied = vm_purgable_control(mach_task_self_, vm_address_t(truncatingIfNeeded: address), VM_PURGABLE_GET_STATE, &now) == KERN_SUCCESS
                        && now & VM_PURGABLE_STATE_MASK == VM_PURGABLE_EMPTY
                }
            }
            address += size
        }
        return ownEmptied
    }

    /// The editor survives an emptying of the process's volatile regions, with the shot's file moved while it is open:
    /// the edit comes out of what the editor holds, not of a second read of a path that no longer leads to the shot.
    /// It does not claim the editor's own picture was among what was emptied.
    func testTheEditorSurvivesTheVolatileRegionsEmptiedWithItsFileMovedAndSavesASeparateFile() async throws {
        let s = try scene()
        let original = try await take(s, width: 400, height: 300)
        let overlay = try await openEditor(s)
        try FileManager.default.moveItem(at: original.url, to: s.desktop.appendingPathComponent("mine.png"))
        emptyVolatileRegions()
        await finish(s, overlay)
        let said = try XCTUnwrap(refusal(s), "no plaque: \(String(describing: s.toast.model.content))")
        XCTAssertEqual(said.body, ScStr.refusal(.notReplaced(.changed)), "the edit could not be made from the picture the editor held")
        XCTAssertEqual(PileScene.names(s.desktop), ["mine.png", original.url.lastPathComponent].sorted(), "the edit was not saved")
        XCTAssertEqual(s.trash.asked, [])
        XCTAssertFalse(s.controller.isBusy)
    }

    /// The editor survives an emptying of the process's volatile regions, with marks drawn and the file moved: the
    /// picture is drawn under the marks, since a picture that cannot be read again would leave the marks alone in the
    /// file. It does not claim the editor's own picture was among what was emptied.
    func testTheEditorSurvivesTheVolatileRegionsEmptiedWithItsFileMovedAndKeepsThePictureUnderTheMarks() async throws {
        let s = try scene()
        let original = try await take(s, width: 400, height: 300)
        let overlay = try await openEditor(s)
        draw(overlay, on: s.display(of: overlay))
        try FileManager.default.moveItem(at: original.url, to: s.desktop.appendingPathComponent("mine.png"))
        emptyVolatileRegions()
        await finish(s, overlay)
        let saved = PileScene.names(s.desktop).filter { $0 != "mine.png" }
        XCTAssertEqual(saved.count, 1, "the edit was not saved: \(PileScene.names(s.desktop))")
        let edit = try XCTUnwrap(saved.first.flatMap { image(s.desktop.appendingPathComponent($0)) }, "the edit is no picture")
        XCTAssertTrue(isPicture(rgb(edit, 3, 3)), "the saved edit lost the picture under its marks: \(rgb(edit, 3, 3)) for \(picture)")
        XCTAssertEqual(s.trash.asked, [])
    }

    /// The control: the editor survives the same emptying of the process's volatile regions with the file left in place.
    /// The edit replaces the file, as it does without it, so this separates the emptying from the move that the two
    /// tests above add to it.
    func testTheEditorSurvivesTheVolatileRegionsEmptiedWithItsFileInPlaceAndReplacesIt() async throws {
        let s = try scene()
        let original = try await take(s, width: 400, height: 300)
        let overlay = try await openEditor(s)
        draw(overlay, on: s.display(of: overlay))
        emptyVolatileRegions()
        await finish(s, overlay)
        XCTAssertEqual(s.trash.moved, [original.url])
        XCTAssertEqual(PileScene.names(s.desktop), [original.url.lastPathComponent])
    }

    func testTheTrashRefusingIsToldWithItsReasonAndBothFilesStay() async throws {
        let s = try scene()
        let original = try await take(s, width: 400, height: 300)
        let overlay = try await openEditor(s)
        draw(overlay, on: s.display(of: overlay))
        s.trash.failure = NSError(domain: NSCocoaErrorDomain, code: 513)
        await finish(s, overlay)
        let said = try XCTUnwrap(refusal(s))
        XCTAssertEqual(said.body, ScStr.refusal(.notReplaced(.trash(.noPermission))))
        XCTAssertEqual(said.body, TrashReasonText.sentence("noPermission"))
        XCTAssertEqual(PileScene.names(s.desktop).count, 2, "the original and the edit beside it")
        XCTAssertTrue(PileScene.names(s.desktop).contains(original.url.lastPathComponent))
        XCTAssertFalse(s.controller.isBusy)
        XCTAssertNil(s.toast.model.editSource, "a refusal plaque offers an Edit")
    }

    // MARK: Twice

    /// After a replacement the thumbnail holds the NEW reading, so the second edit replaces again; and nothing remains of the first.
    func testASecondEditReplacesAgainFromTheNewReading() async throws {
        let s = try scene()
        let original = try await take(s, width: 400, height: 300)
        var overlay = try await openEditor(s)
        draw(overlay, on: s.display(of: overlay))
        await finish(s, overlay)
        let first = try XCTUnwrap(s.toast.model.editSource?.shot, "no Edit on the thumbnail after a replacement")
        XCTAssertEqual(first.url, original.url)
        XCTAssertNotEqual(first.reading.identity, original.reading.identity)

        overlay = try await openEditor(s, count: 2)
        draw(overlay, on: s.display(of: overlay), from: CGPoint(x: 400, y: 300), to: CGPoint(x: 600, y: 400))
        await finish(s, overlay)
        XCTAssertEqual(s.trash.moved, [original.url, original.url], "the second Done did not replace")
        XCTAssertEqual(PileScene.names(s.desktop), [original.url.lastPathComponent])
        XCTAssertNil(refusal(s))
        guard case .picture(_, let caption, _)? = s.toast.model.content else { return XCTFail("\(String(describing: s.toast.model.content))") }
        XCTAssertEqual(caption, ScStr.replaced)
        XCTAssertEqual(s.toast.model.current?.reading, FileShotWriter().reading(of: original.url))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: s.trash.folder.path).count, 2)
    }

    /// While the first replacement is in the move to the Trash: no Edit is on offer, a press on it is dropped, a new
    /// capture is dropped and the old overlay's Return does nothing: one replacement, once.
    func testASecondDoneWhileTheFirstRunsIsDropped() async throws {
        let s = try scene()
        let original = try await take(s, width: 400, height: 300)
        let overlay = try await openEditor(s)
        draw(overlay, on: s.display(of: overlay))
        s.trash.hold()
        overlay.perform(.exit(.confirm))
        await waitUntil("the move to the Trash was reached") { !s.trash.asked.isEmpty }
        XCTAssertTrue(s.controller.isBusy)
        XCTAssertNil(s.toast.model.editSource, "an Edit is offered on a thumbnail that is being written")

        let freezes = s.capture.freezes
        s.toast.model.edit()
        s.controller.editFromThumbnail()
        s.controller.begin(.area)
        overlay.perform(.exit(.confirm))
        await grace(0.2)
        XCTAssertEqual(s.box.count, 1, "a second editor or a capture opened while the first edit was being written")
        XCTAssertEqual(s.capture.freezes, freezes, "a second press froze the screen")
        XCTAssertEqual(s.trash.asked, [original.url], "the original was asked for twice")
        XCTAssertTrue(s.controller.isBusy)

        s.trash.release()
        await waitUntil("the replacement ended") { !s.controller.isBusy }
        XCTAssertEqual(s.trash.moved, [original.url])
        XCTAssertEqual(PileScene.names(s.desktop), [original.url.lastPathComponent])
        XCTAssertEqual(s.board.copies, 2, "a second Done copied again")
    }

    /// While the editor is still being opened (the screen is being frozen): a second press of Edit, a capture and a Done
    /// that no one has are all dropped, and one editor opens.
    func testASecondPressWhileTheEditorIsBeingOpenedIsDropped() async throws {
        let s = try scene()
        let original = try await take(s, width: 400, height: 300)
        s.capture.hold()
        let freezes = s.capture.freezes
        s.toast.model.edit()
        await waitUntil("the freeze was reached") { s.capture.isHeld }
        XCTAssertTrue(s.controller.isBusy)
        s.toast.model.edit()
        s.controller.editFromThumbnail()
        s.controller.begin(.area)
        await grace(0.1)
        XCTAssertEqual(s.capture.freezes, freezes + 1, "a second press froze the screen again")
        XCTAssertEqual(s.box.count, 0)
        s.capture.release()
        await waitUntil("the editor opened") { s.box.count == 1 }
        await grace(0.1)
        XCTAssertEqual(s.box.count, 1, "two editors opened")
        let overlay = try XCTUnwrap(s.box.overlay)
        draw(overlay, on: s.display(of: overlay))
        await finish(s, overlay)
        XCTAssertEqual(s.trash.moved, [original.url], "one replacement")
        XCTAssertEqual(PileScene.names(s.desktop), [original.url.lastPathComponent])
    }

    /// The module is switched off while the screen is being frozen for the editor: no editor opens afterwards.
    func testTheModuleSwitchedOffWhileTheEditorIsBeingOpenedOpensNothing() async throws {
        let s = try scene()
        let original = try await take(s, width: 400, height: 300)
        s.capture.hold()
        s.toast.model.edit()
        await waitUntil("the freeze was reached") { s.capture.isHeld }
        s.controller.cancel()
        s.capture.release()
        await grace(0.2)
        XCTAssertEqual(s.box.count, 0, "an editor opened for a module that was off")
        XCTAssertFalse(s.controller.isBusy)
        XCTAssertEqual(FileShotWriter().reading(of: original.url), original.reading)
        XCTAssertEqual(s.trash.asked, [])
    }

    func testTheModuleSwitchedOffWithTheEditorOpenClosesItAndLeavesTheFile() async throws {
        let s = try scene()
        let original = try await take(s, width: 400, height: 300)
        let overlay = try await openEditor(s)
        s.controller.cancel()
        XCTAssertFalse(s.controller.isBusy)
        overlay.perform(.exit(.confirm))
        await grace(0.1)
        XCTAssertEqual(s.trash.asked, [], "an editor that was closed replaced a file")
        XCTAssertEqual(FileShotWriter().reading(of: original.url), original.reading)
        XCTAssertEqual(PileScene.names(s.desktop), [original.url.lastPathComponent])
        XCTAssertNil(s.toast.model.content)
    }

    // MARK: A shot with no file

    /// A clipboard-only shot: its Edit holds the picture, «Done» copies and saves nothing a new shot would not,
    /// and no original is moved.
    func testAClipboardOnlyShotEditsAndCopiesAndSavesNoFile() async throws {
        let s = try scene(target: .clipboard)
        await s.controller.handOff(try ShotToastRig.picture(width: 400, height: 300))
        let source = try XCTUnwrap(s.toast.model.editSource)
        XCTAssertNil(source.shot, "a shot with no file has no original")
        XCTAssertNotNil(source.held)
        let overlay = try await openEditor(s)
        draw(overlay, on: s.display(of: overlay))
        await finish(s, overlay)
        XCTAssertEqual(s.board.copies, 2)
        XCTAssertEqual(PileScene.names(s.desktop), [], "the clipboard target made a file")
        XCTAssertEqual(s.trash.asked, [])
        guard case .picture(_, let caption, let file)? = s.toast.model.content else { return XCTFail("\(String(describing: s.toast.model.content))") }
        XCTAssertNil(file)
        XCTAssertEqual(caption, ScStr.copied)
        XCTAssertNotNil(s.toast.model.editSource, "the held picture could be edited again")
    }

    /// The setting changed to a folder between the shot and Done: the edit is saved as a new shot by the setting, and
    /// nothing is replaced, since the shot had no file.
    func testAClipboardOnlyShotEditedAfterTheSettingChangedIsSavedAsANewShot() async throws {
        let s = try scene(target: .clipboard)
        await s.controller.handOff(try ShotToastRig.picture(width: 400, height: 300))
        let overlay = try await openEditor(s)
        s.store.set(SaveTarget.desktop.rawValue, for: ScreenshotsSettings.Key.saveTarget)
        await finish(s, overlay)
        XCTAssertEqual(PileScene.names(s.desktop).count, 1, "a new shot")
        XCTAssertEqual(s.trash.asked, [])
        guard case .picture(_, let caption, let file?)? = s.toast.model.content else { return XCTFail("\(String(describing: s.toast.model.content))") }
        XCTAssertEqual(caption, ScStr.savedAndCopied, "a new shot was told as a replacement")
        XCTAssertEqual(file.deletingLastPathComponent().path, s.desktop.path)
    }

    // MARK: A stranger takes the name between the Trash and the claim

    /// The original is in the Trash, the edit keeps its own "(1)" name, and the person is told what is true: a plain save
    /// (Return saves and copies, so «Saved and copied»; ⌘S alone says «Saved»), never «Replaced». The thumbnail's file is
    /// the "(1)" one with its own reading, so a second Edit replaces "(1)" and the stranger is never touched.
    func testANameTakenBetweenTheTwoStepsIsToldAsASaveAndTheSecondEditReplacesTheEditsFileNotTheStranger() async throws {
        let s = try scene()
        let original = try await take(s, width: 400, height: 300)
        let stranger = Data("squatter".utf8)
        let overlay = try await openEditor(s)
        draw(overlay, on: s.display(of: overlay))
        s.trash.after = { url in try? stranger.write(to: url) }
        await finish(s, overlay)
        s.trash.after = nil

        XCTAssertNil(refusal(s), "a taken name was told as a refusal")
        guard case .picture(_, let caption, let file?)? = s.toast.model.content else { return XCTFail("\(String(describing: s.toast.model.content))") }
        XCTAssertEqual(caption, ScStr.savedAndCopied, "a name that was not claimed is told as a plain save")
        XCTAssertNotEqual(caption, ScStr.replaced)
        let beside = s.desktop.appendingPathComponent(original.url.deletingPathExtension().lastPathComponent + " (1).png")
        XCTAssertEqual(file.path, beside.path, "the thumbnail's file is the edit, where it is")
        XCTAssertEqual(try Data(contentsOf: original.url), stranger, "the stranger was written over")
        XCTAssertEqual(s.toast.model.current?.reading, FileShotWriter().reading(of: beside), "the thumbnail holds the edit's own reading")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: s.trash.folder.path).count, 1, "the original is in the Trash")

        // A second Edit, from this thumbnail.
        let second = try await openEditor(s, count: 2)
        draw(second, on: s.display(of: second), from: CGPoint(x: 400, y: 300), to: CGPoint(x: 600, y: 400))
        await finish(s, second)
        XCTAssertEqual(s.trash.moved, [original.url, beside], "the second Edit trashed something that was not its own file")
        XCTAssertEqual(try Data(contentsOf: original.url), stranger, "the stranger was replaced or moved")
        XCTAssertEqual(PileScene.names(s.desktop).count, 2, "the stranger and the edit under the name that freed: \(PileScene.names(s.desktop))")
        guard case .picture(_, let again, let shown?)? = s.toast.model.content else { return XCTFail("\(String(describing: s.toast.model.content))") }
        XCTAssertEqual(again, ScStr.replaced)
        XCTAssertEqual(shown.path, beside.path)
    }

    /// ⌘S alone is «Saved» for that branch.
    func testANameTakenBetweenTheTwoStepsUnderSaveAloneSaysSaved() async throws {
        let s = try scene()
        let original = try await take(s, width: 400, height: 300)
        let overlay = try await openEditor(s)
        draw(overlay, on: s.display(of: overlay))
        s.trash.after = { url in try? Data("squatter".utf8).write(to: url) }
        await finish(s, overlay, .save)
        guard case .picture(_, let caption, _)? = s.toast.model.content else { return XCTFail("\(String(describing: s.toast.model.content))") }
        XCTAssertEqual(caption, ScStr.saved)
        XCTAssertEqual(s.trash.moved, [original.url])
    }

    // MARK: Show in Finder

    /// The capsule's «Show in Finder» is `HelmReveal.inFinder(file.path)`, which asks `HelmReveal.target(for:)` first (read at
    /// `ShotToastView.reveal`): a file that is there is selected; a file that is gone (moved, renamed or trashed after the
    /// thumbnail was drawn) opens the folder it was in, a folder that is gone shows nothing. Finder itself is not
    /// launched here; the decision is what is asserted, on real files, for the file the replacement leaves.
    func testShowInFinderOnAMovedFileOpensItsFolderAndOnAReplacedOneSelectsIt() async throws {
        let s = try scene()
        let original = try await take(s, width: 400, height: 300)
        let overlay = try await openEditor(s)
        await finish(s, overlay)
        let file = try XCTUnwrap(s.toast.model.editSource?.shot?.url)
        XCTAssertEqual(HelmReveal.target(for: file.path), HelmReveal.Target.select(file), "the replaced file is there and is selected")

        let moved = s.desktop.appendingPathComponent("moved.png")
        try FileManager.default.moveItem(at: file, to: moved)
        let folder = HelmReveal.target(for: file.path)
        XCTAssertEqual(folder, HelmReveal.Target.open(s.desktop), "a moved file opens the folder it was in, and selects nothing")
        XCTAssertEqual(HelmReveal.target(for: moved.path), HelmReveal.Target.select(moved))

        try FileManager.default.removeItem(at: s.desktop)
        XCTAssertNil(HelmReveal.target(for: file.path), "a folder that is gone has nothing to show")
        XCTAssertEqual(original.url, file)
    }

    // MARK: The click on the thumbnail

    func testAClickOnTheThumbnailIsEditAndADragOfItIsNot() throws {
        let image = try ShotToastRig.picture()
        let mounted = ShotToastRig.mount(.picture(image, caption: "x", file: nil))
        var edits = 0
        mounted.model.edit = { edits += 1 }
        let view = try XCTUnwrap(mounted.mount.host.everyView(ofType: ShotDragView.self).first, "no drag view over the thumbnail")
        func event(_ type: NSEvent.EventType, at point: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                               eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        view.mouseDown(with: event(.leftMouseDown, at: NSPoint(x: 10, y: 10)))
        view.mouseUp(with: event(.leftMouseUp, at: NSPoint(x: 11, y: 10)))
        XCTAssertEqual(edits, 1, "a click on the thumbnail did not ask for the editor")
        view.mouseUp(with: event(.leftMouseUp, at: NSPoint(x: 11, y: 10)))
        XCTAssertEqual(edits, 1, "a release with no press asked for it")
    }
}
