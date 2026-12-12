import HelmRuntime
import OSLog
import SwiftUI

/// Temporary, opt-in geometry readings for the local Helm Dev bundle, not the published dev channel.
/// No page titles, tab names, selections or search text leave the view.
package enum HelmTabTrace {
    package static let enabled = AppBuild.isDevIdentifier(Bundle.main.bundleIdentifier)
        && ProcessInfo.processInfo.arguments.contains("-HelmTraceTabs")

    private static let log = Logger(subsystem: AppBuild.devIdentifier, category: "TabsGeometry")

    package static func record(_ kind: String, look: HelmBarAppearance?, labels: HeaderTabLabels?,
                               actual: CGRect?, midpoint: CGFloat? = nil, slot: CGRect? = nil, axis: CGFloat? = nil) {
        guard enabled else { return }
        func box(_ rect: CGRect?) -> String {
            guard let rect else { return "-" }
            return [rect.minX, rect.minY, rect.width, rect.height].map { String(Double($0)) }.joined(separator: ",")
        }
        func number(_ x: CGFloat?) -> String { x.map { String(Double($0)) } ?? "-" }
        func delta(from x: CGFloat?) -> String { number((midpoint ?? actual?.midX).flatMap { mid in x.map { mid - $0 } }) }
        log.debug("\(kind, privacy: .public) look=\(look?.rawValue ?? "-", privacy: .public) labels=\(labels?.rawValue ?? "-", privacy: .public) actual=\(box(actual), privacy: .public) slot=\(box(slot), privacy: .public) deltaX=\(delta(from: slot?.midX), privacy: .public) cardX=\(number(axis), privacy: .public) cardDeltaX=\(delta(from: axis), privacy: .public)")
    }
}

extension View {
    @ViewBuilder
    func traceTabGeometry(_ kind: String, look: HelmBarAppearance? = nil, labels: HeaderTabLabels? = nil) -> some View {
        if HelmTabTrace.enabled {
            onGeometryChange(for: TabGeometry.self) {
                TabGeometry(frame: $0.frame(in: .global), look: look, labels: labels)
            } action: { geometry in
                HelmTabTrace.record(kind, look: geometry.look, labels: geometry.labels, actual: geometry.frame)
            }
        } else {
            self
        }
    }
}

private struct TabGeometry: Equatable {
    let frame: CGRect
    let look: HelmBarAppearance?
    let labels: HeaderTabLabels?
}
