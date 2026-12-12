import SwiftUI

/// The scale and shadow belong to the painted icon. The tile, label and input keep their original frames.
enum LaunchpadHoverLift {
    static func target(hovered: Bool, available: Bool, reduceMotion: Bool) -> CGFloat {
        hovered && available && !reduceMotion ? 1 : 0
    }

    static func scale(at progress: CGFloat) -> CGFloat { 1 + 0.06 * progress }
}

extension View {
    func launchpadHoverShadow(_ progress: CGFloat, scale: CGFloat = 1) -> some View {
        shadow(color: .black.opacity(0.22 * Double(progress)), radius: 5 * scale, y: 3 * scale)
    }
}

/// The interpolated progress draws the mark and supplies the folder handoff. No frame sample publishes screen state.
@Animatable struct LaunchpadHoverMark: ViewModifier {
    var progress: CGFloat
    /// A hold or a suppression replaces the presentation sample, even if its animation target did not change.
    @AnimatableIgnored let fixedProgress: CGFloat?
    @AnimatableIgnored let wellSide: CGFloat?
    @AnimatableIgnored let onSample: ((CGFloat) -> Void)?

    func body(content: Content) -> some View {
        let p = fixedProgress ?? min(1, max(0, progress))
        content
            .background {
                if let wellSide {
                    RoundedRectangle(cornerRadius: LaunchpadFolderMorph.wellRadius(wellSide), style: .continuous)
                        .fill(LaunchpadMetrics.wellFill)
                        .frame(width: wellSide, height: wellSide)
                        .launchpadHoverShadow(p)
                }
            }
            .launchpadHoverShadow(wellSide == nil ? p : 0)
            .scaleEffect(LaunchpadHoverLift.scale(at: p))
            .onChange(of: p, initial: true) { _, value in onSample?(value) }
            .onDisappear { onSample?(0) }
    }
}

extension EnvironmentValues {
    @Entry var launchpadPageDragging = false
}
