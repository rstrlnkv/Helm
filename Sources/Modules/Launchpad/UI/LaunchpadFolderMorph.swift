import SwiftUI
import HelmUI

/// The visible well, not the mark's transparent margin, label or grid cell. Read the drawn page, including lift previews.
struct LaunchpadFolderSource {
    let entry: LaunchpadEntry
    let cell: CGRect
    let geometry: LaunchpadGeometry
    var hover: CGFloat = 0

    var mark: CGFloat { entry.isLarge ? geometry.largeMark : geometry.icon }
    var edge: CGFloat? { entry.isLarge ? geometry.largeEdge : nil }
    func matchesPreview(of other: LaunchpadFolderSource) -> Bool {
        guard mark == other.mark, edge == other.edge,
              case .folder(_, _, let apps, _) = entry, case .folder(_, _, let otherApps, _) = other.entry else { return false }
        return apps == otherApps
    }

    var well: CGFloat { LaunchpadFolderMark.well(mark, edge: edge) }
    var rect: CGRect {
        let inset = LaunchpadFolderMark.inset(mark, edge: edge)
        let rest = CGRect(x: cell.midX - well / 2, y: cell.minY + geometry.iconTop + inset, width: well, height: well)
        let expansion = well * (LaunchpadHoverLift.scale(at: hover) - 1) / 2
        return rest.insetBy(dx: -expansion, dy: -expansion)
    }
}

extension LaunchpadScreenState {
    func folderSource(_ id: UUID, offset: CGFloat = 0, hover: CGFloat = 0) -> LaunchpadFolderSource? {
        guard pages.indices.contains(page), slots.indices.contains(page),
              let index = pages[page].firstIndex(where: { $0.id == id.uuidString }), slots[page].indices.contains(index) else { return nil }
        let entry = pages[page][index]
        guard case .folder = entry else { return nil }
        let cell = geometry.frame(of: slots[page][index]).offsetBy(dx: offset, dy: geometry.gridTop)
        let source = LaunchpadFolderSource(entry: entry, cell: cell, geometry: geometry, hover: hover)
        guard CGRect(origin: .zero, size: geometry.size).contains(source.rect) else { return nil }
        return source
    }
}

/// One visit, retained by its outgoing view. Updating the sampled progress does not publish state.
@MainActor final class LaunchpadFolderFlight {
    enum Exit {
        case back(CGRect)
        case fade(CGFloat)

        var fadesInPlace: Bool { if case .fade = self { true } else { false } }
    }

    let folder: UUID
    let ticket = UUID()
    let source: LaunchpadFolderSource?
    var progress: CGFloat = 0
    private(set) var exit: Exit?
    var heldHover: CGFloat? {
        guard let hover = source?.hover, hover > 0 else { return nil }
        return hover
    }

    init(folder: UUID, source: LaunchpadFolderSource?) {
        self.folder = folder
        self.source = source
    }

    func dismiss(to target: LaunchpadFolderSource?, settled: Bool) {
        if let source, let target, source.matchesPreview(of: target), settled || source.rect == target.rect {
            exit = .back(target.rect)
        } else {
            exit = .fade(settled ? 1 : progress)
        }
    }
}

/// Both directions sample the same path. The preview and card contents take turns inside a single moving contour.
struct LaunchpadFolderMorph {
    let source: CGRect?
    let card: CGRect
    let reduceMotion: Bool

    func frame(at progress: CGFloat) -> Frame {
        let p = max(0, min(1, progress))
        guard let source, !reduceMotion else {
            return Frame(rect: card, radius: HelmRadius.panel, plateOpacity: p, material: 1, preview: 0, contents: p)
        }
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { p == 0 ? a : p == 1 ? b : a + (b - a) * p }
        func ramp(_ start: CGFloat, _ end: CGFloat) -> Double { Double(max(0, min(1, (p - start) / (end - start)))) }
        let rect = CGRect(x: mix(source.minX, card.minX), y: mix(source.minY, card.minY),
                          width: mix(source.width, card.width), height: mix(source.height, card.height))
        return Frame(rect: rect, radius: mix(Self.wellRadius(source.width), HelmRadius.panel),
                     plateOpacity: Self.tileOwnsWell(at: p) ? 0 : 1, material: ramp(0, 0.75),
                     preview: 1 - ramp(0.18, 0.65), contents: ramp(0.42, 0.92))
    }

    static func wellRadius(_ side: CGFloat) -> CGFloat { side * LaunchpadMetrics.wellCorner }

    /// At rest the original tile owns its mark. At any positive morph progress the travelling plate owns it instead.
    static func tileOwnsWell(at progress: CGFloat) -> Bool { progress <= 0 }

    struct Frame {
        let rect: CGRect
        let radius: CGFloat
        let plateOpacity: Double
        let material: Double
        let preview: Double
        let contents: Double

        var shape: RoundedRectangle { RoundedRectangle(cornerRadius: radius, style: .continuous) }
        var center: CGPoint { CGPoint(x: rect.midX, y: rect.midY) }

        func place(_ shape: some View) -> some View {
            shape.frame(width: rect.width, height: rect.height).position(center)
        }
    }
}

private extension EnvironmentValues {
    @Entry var folderMorphSample = FolderMorphSample()
}

private struct FolderMorphSample {
    var progress: CGFloat = 1
    var opacity: Double = 1
    var exit: LaunchpadFolderFlight.Exit?

    func frame(in morph: LaunchpadFolderMorph) -> LaunchpadFolderMorph.Frame {
        switch exit {
        case .back(let rect):
            LaunchpadFolderMorph(source: rect, card: morph.card, reduceMotion: morph.reduceMotion).frame(at: progress)
        case .fade(let frozen): morph.frame(at: frozen)
        case nil: morph.frame(at: progress)
        }
    }
}

/// The plate and the live controls read the same presentation progress, including on a reversal.
struct FolderMorphTransition: Transition {
    let flight: LaunchpadFolderFlight

    func body(content: Content, phase: TransitionPhase) -> some View {
        let exit = phase == .didDisappear ? flight.exit : nil
        let fading = if case .fade = exit { true } else { false }
        return content.modifier(Progress(value: phase.isIdentity ? 1 : 0, opacity: fading ? 0 : 1, exit: exit))
            .allowsHitTesting(phase != .didDisappear)
            .accessibilityHidden(phase == .didDisappear)
    }

    @Animatable fileprivate struct Progress: ViewModifier {
        var value: CGFloat
        var opacity: Double
        @AnimatableIgnored let exit: LaunchpadFolderFlight.Exit?

        func body(content: Content) -> some View {
            content.environment(\.folderMorphSample, FolderMorphSample(progress: value, opacity: opacity, exit: exit))
        }
    }
}

/// One decorative plate per transitioning folder; the preview has no well of its own.
struct FolderMorphPlate<Preview: View>: View {
    let flight: LaunchpadFolderFlight
    let morph: LaunchpadFolderMorph
    @ViewBuilder let preview: Preview
    @Environment(\.folderMorphSample) private var sample

    var body: some View {
        let frame = sample.frame(in: morph)
        let hover = morph.reduceMotion ? 0 : flight.source?.hover ?? 0
        ZStack {
            frame.place(frame.shape.fill(.regularMaterial).opacity(frame.material)
                .overlay {
                    frame.shape.fill(LaunchpadMetrics.wellFill)
                        .launchpadHoverShadow(hover, scale: LaunchpadHoverLift.scale(at: hover))
                        .opacity(1 - frame.material)
                })
            if frame.preview > 0, let source = flight.source {
                // The preview is drawn at its unscaled size, even if the opening well was lifted.
                preview.scaleEffect(min(1.6, min(frame.rect.width, frame.rect.height) / source.well))
                    .opacity(frame.preview)
                    .position(frame.center)
            }
        }
        .opacity(frame.plateOpacity * sample.opacity)
        .onChange(of: sample.progress, initial: true) { _, progress in
            if flight.exit == nil { flight.progress = progress }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The native controls stay in their real layout. The plate clips their reveal without scaling the editor or the grid.
struct FolderMorphContents: ViewModifier {
    let morph: LaunchpadFolderMorph
    @Environment(\.folderMorphSample) private var sample

    func body(content: Content) -> some View {
        let frame = sample.frame(in: morph)
        content.opacity(frame.contents * sample.opacity)
            .mask { frame.place(frame.shape) }
    }
}

/// The tile and plate use the same progress for the paint handoff, independently of hover.
struct FolderTileWell: ViewModifier {
    let side: CGFloat
    let travelling: Bool
    let animation: Animation?
    var heldHover: CGFloat?
    var sampleHover: ((CGFloat) -> Void)?

    func body(content: Content) -> some View {
        content.modifier(Handoff(progress: travelling ? 1 : 0))
            // Releasing a press can clear the wash in the same update. Do not inherit its slower fade.
            .animation(animation, value: travelling)
    }

    @Animatable fileprivate struct Handoff: ViewModifier {
        var progress: CGFloat

        func body(content: Content) -> some View {
            content.opacity(LaunchpadFolderMorph.tileOwnsWell(at: progress) ? 1 : 0)
        }
    }
}
