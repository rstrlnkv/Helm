import HelmRuntime
import HelmTestSupport
import XCTest
@testable import Module_Uninstaller_Engine
@testable import Module_Uninstaller_UI

@MainActor
final class SharedRemovalTests: XCTestCase {
    private enum Entry: CaseIterable { case review, door, orphans, offer }

    private let app = InstalledApp(name: "Tool", bundleID: "com.example.tool", path: "/Test/Tool.app")
    private let item = Leftover(path: "/Test/cache", kind: .caches, sizeBytes: 1, matchedByName: false)

    private func prepared(_ result: UninstallResult? = nil) async
        -> (AnsweringWork, UninstallerViewModel, TrashedLeftoversModel) {
        let group = TrashedAppLeftovers(bundleID: "com.example.gone", name: "Gone",
                                        appPath: "/Test/Gone.app", leftovers: [item])
        let work = AnsweringWork(apps: [app], removal: result ?? UninstallResult(
            trashed: [item.path], freedBytes: 1), offers: [group])
        let model = modelOver(work)
        await model.reloadApps()
        model.setChecked(app, true)
        await model.prepareReview()
        model.orphans.selected = [item.path]
        let offer = TrashedLeftoversModel(uvm: model)
        await offer.load()
        XCTAssertEqual(model.groups.count, 1)
        XCTAssertEqual(offer.selected, [item.path])
        return (work, model, offer)
    }

    private func press(_ entry: Entry, _ model: UninstallerViewModel, _ offer: TrashedLeftoversModel,
                       refused: Bool) async {
        switch entry {
        case .review: await model.removeSelection()
        case .orphans: await model.orphans.trashSelected()
        case .door:
            let candidate = AppRemovalCandidate(bundleID: app.bundleID, path: app.path, name: app.name)
            let report = await model.remove(candidate, quittingIfRunning: false)
            XCTAssertEqual(report.outcome, refused ? .busy : .moved)
        case .offer:
            let close = await offer.removeSelection()
            XCTAssertEqual(close, !refused)
        }
    }

    func testClosingAnOfferCannotDeclineAStillPendingRefusal() async {
        let refusal = TrashFailureInfo(path: item.path, reason: .systemRefused, message: "denied")
        let (work, _, offer) = await prepared(UninstallResult(
            trashed: [], freedBytes: 0, failures: [refusal]))
        work.holdRemovals.value = true
        let remove = Task { await offer.removeSelection() }
        await waitUntil("offer reached its worker") { work.batches.count == 1 }
        XCTAssertTrue(offer.busy)
        offer.stopWatching()
        await offer.answered()
        let early = work.dismissed
        work.holdRemovals.value = false
        let close = await remove.value
        XCTAssertFalse(close)
        XCTAssertEqual(offer.failures.map(\.path), [item.path])
        XCTAssertTrue(early.isEmpty, "A pending removal has no result to decline")
        XCTAssertTrue(work.dismissed.isEmpty, "A refusal must remain eligible after closing")
    }

    func testRefreshStartedBeforeRemovalCannotReplaceItsGroups() async {
        let (work, _, offer) = await prepared()
        let original = offer.groups
        let before = work.calls.count
        work.refreshedOffers.value = []
        work.holdOffers.value = true
        var voided = false
        offer.onVoid = { voided = true }
        let refresh = Task { await offer.refresh() }
        await waitUntil("offer refresh started") { work.calls.count > before }
        XCTAssertEqual(work.calls.last, .trashedAppLeftovers)
        work.holdRemovals.value = true
        let remove = Task { await offer.removeSelection() }
        await waitUntil("offer removal started") { work.batches.count == 1 }
        XCTAssertTrue(offer.busy)
        work.holdOffers.value = false
        await refresh.value
        let duringRemoval = offer.groups
        work.holdRemovals.value = false
        let close = await remove.value
        XCTAssertTrue(close)
        XCTAssertEqual(duringRemoval, original)
        XCTAssertFalse(voided)
        XCTAssertEqual(work.dismissed, ["com.example.gone"])
    }

    func testRefreshCannotReplaceGroupsAfterRemovalFinishes() async {
        let (work, _, offer) = await prepared()
        let original = offer.groups
        let before = work.calls.count
        work.refreshedOffers.value = []
        work.holdOffers.value = true
        let refresh = Task { await offer.refresh() }
        await waitUntil("offer refresh started") { work.calls.count > before }
        XCTAssertEqual(work.calls.last, .trashedAppLeftovers)
        let close = await offer.removeSelection()
        XCTAssertTrue(close)
        XCTAssertFalse(offer.busy)
        work.holdOffers.value = false
        await refresh.value
        XCTAssertEqual(offer.groups, original)
        XCTAssertEqual(work.dismissed, ["com.example.gone"])
    }

    func testEveryEntryRefusesAllFourPressesUntilItsWorkerReturns() async {
        for owner in Entry.allCases {
            let (work, model, offer) = await prepared()
            let start = work.calls.count
            work.holdRemovals.value = true
            let first = Task { await self.press(owner, model, offer, refused: false) }
            await waitUntil("worker received \(owner)") { work.calls.count > start }
            let expected: AnsweringWork.Call = owner == .door
                ? .removeApp(app.path, quitting: false)
                : .trashPaths([owner == .review ? app.path : item.path], quitting: false)
            XCTAssertEqual(Array(work.calls.dropFirst(start)), [expected])
            XCTAssertTrue(model.busy, "\(owner)")
            XCTAssertEqual(model.removingSelection, owner == .review)
            let before = work.calls
            for other in Entry.allCases {
                let pair = "\(owner) then \(other)"
                let done = Locked(false)
                let second = Task {
                    await self.press(other, model, offer, refused: true)
                    done.value = true
                }
                await waitUntil(pair, within: .seconds(1)) { done.value || work.calls != before }
                XCTAssertEqual(work.calls, before, pair)
                XCTAssertTrue(done.value, pair)
                if !done.value {
                    work.holdRemovals.value = false
                    await second.value
                    break
                }
                XCTAssertEqual(model.checked, [app.path], pair)
                XCTAssertEqual(model.groups.count, 1, pair)
                XCTAssertEqual(model.orphans.selected, [item.path], pair)
                XCTAssertEqual(offer.selected, [item.path], pair)
                XCTAssertNil(model.resultBanner, pair)
                XCTAssertNil(model.orphans.banner, pair)
                XCTAssertNil(offer.outcome, pair)
                XCTAssertEqual(model.orphans.busy, owner == .orphans, pair)
                XCTAssertEqual(offer.busy, owner == .offer, pair)
                XCTAssertTrue(model.busy, pair)
                XCTAssertEqual(model.removingSelection, owner == .review, pair)
            }
            work.holdRemovals.value = false
            await first.value
            XCTAssertFalse(model.busy)
            XCTAssertFalse(model.removingSelection)
            XCTAssertFalse(offer.busy)
            XCTAssertFalse(model.orphans.busy)
            XCTAssertEqual(work.dismissed, owner == .offer ? ["com.example.gone"] : [])
            XCTAssertEqual(work.calls.filter { $0 == .scanOrphans }.count, owner == .orphans ? 1 : 0)
            XCTAssertEqual(model.orphans.removedCount, owner == .orphans ? 1 : 0)
            XCTAssertEqual(model.resultBanner != nil, owner == .review)
            await press(.door, model, offer, refused: false)
            XCTAssertEqual(work.calls.last, .removeApp(app.path, quitting: false))
        }
    }

    func testRescanAndListReloadStillExcludeOtherRemovals() async {
        for owner in [Entry.orphans, .review] {
            let (work, model, offer) = await prepared()
            let start = work.calls.count
            if owner == .orphans { work.holdOrphanScan.value = true } else { work.holdSizes() }
            let first = Task { await self.press(owner, model, offer, refused: false) }
            let followUp: AnsweringWork.Call = owner == .orphans ? .scanOrphans : .appSizes
            await waitUntil("follow-up after \(owner)") {
                work.calls.dropFirst(start).contains(followUp)
            }
            XCTAssertEqual(work.batches.count, 1)
            XCTAssertTrue(model.busy)
            let banner = model.resultBanner
            await press(.offer, model, offer, refused: true)
            await press(.door, model, offer, refused: true)
            XCTAssertEqual(model.resultBanner, banner)
            XCTAssertEqual(work.batches.count, 1)
            XCTAssertTrue(work.dismissed.isEmpty)
            work.land()
            work.holdOrphanScan.value = false
            await first.value
            XCTAssertFalse(model.busy)
            await press(.offer, model, offer, refused: false)
            XCTAssertEqual(work.dismissed, ["com.example.gone"])
        }
    }

    func testOfferStillOwnsRemovalWhenTheRecordIsWritten() async {
        let (work, model, offer) = await prepared()
        let observed = Locked(false)
        work.onDismiss.value = { [weak model, weak offer] in
            observed.value = true
            XCTAssertEqual(model?.busy, true)
            XCTAssertEqual(offer?.busy, true)
        }
        await press(.offer, model, offer, refused: false)
        XCTAssertTrue(observed.value)
        XCTAssertFalse(model.busy)
        await press(.orphans, model, offer, refused: false)
        XCTAssertEqual(model.orphans.removedCount, 1)
    }

    func testRefusalPreservesExistingReportsAndAStoppedOwnerFinishes() async {
        let failure = TrashFailureInfo(path: item.path, reason: .systemRefused, message: "denied")
        let (work, model, offer) = await prepared(UninstallResult(
            trashed: [], freedBytes: 0, failures: [failure]))
        let close = await offer.removeSelection()
        XCTAssertFalse(close)
        XCTAssertFalse(model.busy)
        await model.orphans.trashSelected()
        XCTAssertFalse(model.busy)
        let banner = model.orphans.banner
        let outcome = offer.outcome
        XCTAssertNotNil(banner)
        XCTAssertNotNil(outcome)
        model.orphans.selected = [item.path]
        work.holdRemovals.value = true
        let door = Task { await self.press(.door, model, offer, refused: false) }
        await waitUntil("door reached worker") { work.calls.last == .removeApp(self.app.path, quitting: false) }
        let before = work.calls
        await model.orphans.trashSelected()
        await press(.offer, model, offer, refused: true)
        XCTAssertEqual(model.orphans.banner, banner)
        XCTAssertEqual(model.orphans.failures.map(\.path), [item.path])
        XCTAssertEqual(offer.outcome, outcome)
        XCTAssertEqual(offer.failures.map(\.path), [item.path])
        XCTAssertEqual(work.calls, before)
        model.stop()
        work.holdRemovals.value = false
        await door.value
        XCTAssertFalse(model.busy)
        await model.removeSelection()
        model.orphans.selected = [item.path]
        await model.orphans.trashSelected()
        let stopped = await offer.removeSelection()
        XCTAssertTrue(stopped)
        XCTAssertEqual(work.calls, before)
    }

    func testHeldBatchesReleaseTheModelWithoutSettlingTheOffer() async {
        let (work, model, offer) = await prepared(UninstallResult(
            trashed: [], freedBytes: 0, stillRunning: [app.path]))
        await model.removeSelection()
        XCTAssertEqual(model.step, .review)
        XCTAssertNotNil(model.resultBanner)
        XCTAssertFalse(model.busy)
        let close = await offer.removeSelection()
        XCTAssertFalse(close)
        XCTAssertFalse(offer.busy)
        XCTAssertFalse(model.busy)
        XCTAssertEqual(offer.selected, [item.path])
        XCTAssertTrue(work.dismissed.isEmpty)
        await model.removeSelection()
        XCTAssertEqual(work.batches.map { $0.paths }, [[app.path], [item.path], [app.path]])
        XCTAssertFalse(model.busy)
    }

    func testEmptyPressesAndIndependentModels() async {
        let (work, model, offer) = await prepared()
        let empty = modelOver(work)
        offer.selected = []
        let before = work.calls
        await empty.removeSelection()
        await empty.orphans.trashSelected()
        let close = await offer.removeSelection()
        XCTAssertTrue(close)
        XCTAssertEqual(work.calls, before)
        XCTAssertFalse(empty.busy)
        XCTAssertFalse(model.busy)

        work.holdRemovals.value = true
        let first = Task { await model.orphans.trashSelected() }
        await waitUntil("orphan batch arrived") { work.batches.count == 1 }
        let (otherWork, other, otherOffer) = await prepared()
        await press(.review, other, otherOffer, refused: false)
        XCTAssertEqual(otherWork.batches.count, 1)
        XCTAssertTrue(model.busy)
        let mayClose = await offer.removeSelection()
        XCTAssertFalse(mayClose)
        model.stop()
        work.holdRemovals.value = false
        await first.value
        XCTAssertFalse(model.busy)
        XCTAssertFalse(model.orphans.busy)
        XCTAssertEqual(model.orphans.removedCount, 1)
        XCTAssertFalse(model.orphans.scanned)
        XCTAssertFalse(work.calls.contains(.scanOrphans))
    }
}
