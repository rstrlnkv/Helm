import HelmAppStrings
import HelmUI
import SwiftUI

struct DevWindowGeometrySection: View {
    @ObservedObject var geometry: DevWindowGeometry

    var body: some View {
        HelmSettingsSection(AppStr.developerSection) {
            LabeledContent(AppStr.devCardInset) {
                HStack {
                    Button(AppStr.devGeometryDefault) { geometry.setInset(nil) }
                        .disabled(geometry.preferences.insetPixels == nil)
                    Stepper(value: Binding(get: { geometry.displayedInset }, set: { geometry.setInset($0) }),
                            in: DevWindowGeometry.insetRange) {
                        Text(verbatim: "\(geometry.displayedInset) px").monospacedDigit()
                    }
                    .accessibilityLabel(AppStr.devCardInset)
                    .accessibilityIdentifier("DevCardInset")
                }
                .fixedSize()
            }
            LabeledContent(AppStr.devWindowRadius) {
                HStack {
                    Button(AppStr.devRadiusSystem) { geometry.setWindowRadius(nil) }
                        .disabled(geometry.preferences.windowRadius == nil)
                    Stepper(value: Binding(get: { displayedRadius }, set: { geometry.setWindowRadius($0) }),
                            in: DevWindowGeometry.radiusRange) {
                        Text(verbatim: "\(displayedRadius) pt").monospacedDigit()
                    }
                    .accessibilityLabel(AppStr.devWindowRadius)
                    .accessibilityIdentifier("DevWindowRadius")
                }
                .fixedSize()
                .disabled(!geometry.canSetWindowRadius)
            }
        }
    }

    private var displayedRadius: Int {
        geometry.preferences.windowRadius ?? Int((geometry.systemRadius ?? HelmRadius.window).rounded())
            .clamped(to: DevWindowGeometry.radiusRange)
    }
}
