import Combine
import CoreGraphics
import Foundation
import HelmRuntime

/// Two hidden geometry overrides. The controls unlock for this window's lifetime;
/// their values survive a relaunch in the current app's preferences domain.
@MainActor final class DevWindowGeometry: ObservableObject {
    struct Preferences: Equatable {
        var insetPixels: Int?
        var windowRadius: Int?

        func insetPoints(scale: CGFloat) -> CGFloat {
            guard let insetPixels, scale.isFinite, scale >= 1 else { return ShellGeometry.inset }
            return CGFloat(insetPixels) / scale
        }
    }

    static let insetRange = 0...16
    static let radiusRange = 1...48
    private static let insetKey = "devCardInsetPixels"
    private static let radiusKey = "devWindowRadiusPoints"

    let isAvailable: Bool
    private let store: NamespacedStore
    private var presses = 0
    @Published private(set) var isUnlocked = false
    @Published private(set) var preferences: Preferences
    @Published private(set) var scale: CGFloat = 1
    @Published private(set) var systemRadius: CGFloat?
    @Published private(set) var canSetWindowRadius = false

    init(store: NamespacedStore = AppSettings.store, bundleID: String? = Bundle.main.bundleIdentifier) {
        self.store = store
        isAvailable = bundleID == AppBuild.releaseIdentifier || AppBuild.isDevIdentifier(bundleID)
        preferences = isAvailable ? Preferences(
            insetPixels: (store.object(Self.insetKey) as? Int).map { $0.clamped(to: Self.insetRange) },
            windowRadius: (store.object(Self.radiusKey) as? Int).map { $0.clamped(to: Self.radiusRange) }
        ) : Preferences()
    }

    func pressBuildNumber() {
        guard isAvailable, !isUnlocked else { return }
        presses += 1
        if presses == 10 { isUnlocked = true }
    }

    var displayedInset: Int {
        preferences.insetPixels ?? Int((ShellGeometry.inset * scale).rounded())
    }

    func updateScale(_ scale: CGFloat) {
        if scale.isFinite, (1...4).contains(scale), self.scale != scale { self.scale = scale }
    }

    func updateSystemRadius(_ radius: CGFloat?) {
        if systemRadius != radius { systemRadius = radius }
    }

    func setRadiusSupport(_ supported: Bool) {
        if canSetWindowRadius != supported { canSetWindowRadius = supported }
    }

    func setInset(_ pixels: Int?) {
        guard isAvailable else { return }
        let pixels = pixels.map { $0.clamped(to: Self.insetRange) }
        guard pixels != preferences.insetPixels else { return }
        store.set(pixels, for: Self.insetKey)
        preferences.insetPixels = pixels
    }

    func setWindowRadius(_ points: Int?) {
        guard isAvailable else { return }
        let points = points.map { $0.clamped(to: Self.radiusRange) }
        guard points != preferences.windowRadius else { return }
        store.set(points, for: Self.radiusKey)
        preferences.windowRadius = points
    }
}
