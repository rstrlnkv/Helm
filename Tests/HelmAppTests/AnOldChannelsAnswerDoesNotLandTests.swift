@testable import HelmRuntime
import HelmTestSupport
import XCTest
@testable import HelmApp

/// **An answer for the channel just left does not land on the card.** Switching
/// channels drops the other channel's offer and asks again while the first question may
/// still be in flight: coming back last, it must not write over the new answer, and its
/// end must not clear the spinner of the check still waiting.
@MainActor
final class AnOldChannelsAnswerDoesNotLandTests: XCTestCase {

    /// Holds every caller of `hold()` until `release` is called; each feed closure decides whether to call it.
    private actor Gate {
        private var waiting: [CheckedContinuation<Void, Never>] = []
        private(set) var arrived = 0
        nonisolated let count = LockedCount()
        func hold() async { arrived += 1; count.bump(); await withCheckedContinuation { waiting.append($0) } }
        func release() { waiting.forEach { $0.resume() }; waiting = [] }
        func releaseOldest() { if !waiting.isEmpty { waiting.removeFirst().resume() } }
    }

    private let devList = "[]"

    private func service(feed: @escaping UpdateService.Feed) -> UpdateService {
        let backing = InMemoryKeyValueStore()
        backing.set("beta", forKey: "updateChannel")
        let m = UpdateManifest(schema: 1, repository: "rstrlnkv/Helm", commit: String(repeating: "a", count: 40),
                               tag: "v999.0.0-alpha.2189", platform: "macOS", bundleID: "com.helm.app",
                               helperID: "com.helm.app.launchpad", signatureKind: "adhoc",
                               version: "999.0.0", phase: .dev, build: 2189, asset: "Helm-999.0.0.zip",
                               sha256: String(repeating: "b", count: 64))
        return UpdateService(notices: FakeAutomationNotice(),
                      store: AppSettings.store.over(InMemoryKeyValueStore()),
                      feed: { req in
                          if req.url!.path.contains("/commits/") {
                              let bytes = try JSONEncoder().encode(["sha": m.commit])
                              return (bytes, HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
                          }
                          return try await feed(req)
                      }, channelBacking: backing,
                      installed: .init(version: "0.12.0", build: 2187, phase: .beta),
                      readPage: { _ in [m] })
    }

    func testTheBetaAnswerHeldBehindTheSwitchDoesNotEraseTheDevOffer() async {
        let gate = Gate()
        let s = service { [devList] req in
            if await gate.arrived == 0 {
                await gate.hold()
                return (Data(), HTTPURLResponse(url: req.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!)
            }
            return (Data(devList.utf8), HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }

        s.checkNow()
        await waitUntil("the Beta question is held") { gate.count.value == 1 }
        await grace()
        s.setChannel(.dev)
        await waitUntil("the Dev offer") { s.available?.version == "v999.0.0-alpha.2189" }

        await gate.release()
        await grace()

        XCTAssertEqual(s.available?.version, "v999.0.0-alpha.2189", "the old channel's answer replaced the offer")
    }

    func testAnAutomaticCheckFinishingDuringAManualOneLeavesTheSpinner() async {
        let gate = Gate()
        let s = service { req in
            // The first question (the manual one) is held; the automatic one answers at once.
            if await gate.arrived == 0 { await gate.hold() }
            return (Data(), HTTPURLResponse(url: req.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!)
        }

        s.checkNow()
        await waitUntil("the manual check is held") { s.checking }
        await grace()
        s.checkOnLaunch()   // automatic: no stamp, so it asks
        await grace()

        XCTAssertTrue(s.checking, "an automatic check's end stopped a manual check's spinner")

        await gate.release()
        await waitUntil("the manual answer ends the spinner") { !s.checking }
    }

    func testAnOlderManualCheckFinishingLateLeavesTheNewerOnesSpinner() async {
        let gate = Gate()
        let s = service { req in
            await gate.hold()
            return (Data(), HTTPURLResponse(url: req.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!)
        }

        s.checkNow()
        await waitUntil("the first manual check is held") { gate.count.value == 1 }
        s.checkNow()
        await waitUntil("the second manual check is held") { gate.count.value == 2 }

        await gate.releaseOldest()
        await grace()
        XCTAssertTrue(s.checking, "the older manual check's end stopped the newer one's spinner")

        await gate.release()
        await waitUntil("the newest answer ends the spinner") { !s.checking }
    }

    func testABetaQuestionThatFailsAfterTheSwitchLeavesNoFailureNote() async {
        struct Down: Error {}
        let gate = Gate()
        let s = service { [devList] req in
            if await gate.arrived == 0 {
                await gate.hold()
                throw Down()
            }
            return (Data(devList.utf8), HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }

        s.checkNow()
        await waitUntil("the Beta question is held") { gate.count.value == 1 }
        s.setChannel(.dev)
        await waitUntil("the Dev offer") { s.available?.version == "v999.0.0-alpha.2189" }

        await gate.release()
        await grace()

        XCTAssertNil(s.note, "the channel left failed and its failure landed on the new channel's card")
    }
}
