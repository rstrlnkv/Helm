import AppKit
import HelmUI
import os
import XCTest
@testable import HelmApp

@MainActor
final class MixedTabDrawingTests: XCTestCase {
    func testMixedTabImageDrawsOnABackgroundThread() async throws {
        // Earlier macOS uses a plain symbol and has no drawing callback.
        guard #available(macOS 27, *) else { return }
        let strip = TabsStrip()
        let tab = HelmHeaderTab(id: "a", title: "Tab A", symbol: "circle")
        strip.apply(HelmTabsDeclaration(tabs: [tab], selected: tab.id, enabled: true,
                                        style: .iconsAndText, increasedContrast: false, select: { _ in }))
        let glass = try XCTUnwrap(strip.subviews.first as? NSGlassEffectView)
        let control = try XCTUnwrap(glass.contentView as? NSSegmentedControl)
        let image = try XCTUnwrap(control.image(forSegment: 0))
        let rep = try XCTUnwrap(image.representations.first as? NSCustomImageRep)

        // This strip is never mounted. Only this worker uses the rep after handoff.
        let drawing = OSAllocatedUnfairLock(uncheckedState: rep)
        let drewInk = await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                continuation.resume(returning: drawing.withLockUnchecked { rep in
                    guard !Thread.isMainThread else { return false }
                    return autoreleasepool {
                        let side = 32
                        let rowBytes = side * 4
                        let rgba = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
                        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                                                      bytesPerRow: rowBytes, space: CGColorSpaceCreateDeviceRGB(),
                                                      bitmapInfo: rgba),
                              let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return false }
                        context.clear(CGRect(x: 0, y: 0, width: side, height: side))
                        let previous = NSGraphicsContext.current
                        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
                        defer { NSGraphicsContext.current = previous }
                        return rep.draw() && stride(from: 3, to: rowBytes * side, by: 4).contains { pixels[$0] != 0 }
                    }
                })
            }
        }
        XCTAssertTrue(drewInk, "The mixed template must draw ink off the main thread")
    }
}
