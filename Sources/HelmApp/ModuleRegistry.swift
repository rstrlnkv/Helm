import HelmContract
import HelmUI
import Module_KeepAwake_UI
import Module_VPN_UI
import Module_Uninstaller_UI
import Module_Homebrew_UI
import Module_Leftovers_UI
import Module_Disk_UI
import Module_Duplicates_UI
import Module_Autopilot_UI
import Module_Layout_UI
import Module_Screenshots_UI
import Module_Launchpad_UI

/// All compiled-in module descriptors. Add future modules here.
@MainActor enum ModuleRegistry {
    static let all: [any ModuleDescriptor] = [KeepAwakeDescriptor(), VPNDescriptor(), UninstallerDescriptor(), ScreenshotsDescriptor(), HomebrewDescriptor(), LeftoversDescriptor(), DiskDescriptor(), DuplicatesDescriptor(), AutopilotDescriptor(), LayoutDescriptor(), LaunchpadDescriptor(removal: { ModuleHost.shared.appRemoval }, barAppearance: { AppSettings.barAppearance }), TweaksDescriptor()]

    /// The descriptor an id names, or nil for an id from a store written by
    /// another build. One search for everything that reads a stored
    /// arrangement: the sidebar, the panel, the composer, the status menu.
    static func descriptor(_ id: String) -> (any ModuleDescriptor)? {
        all.first { $0.idRaw == id }
    }
}

extension ModuleDescriptor {
    /// `id`/`metadata`/`category` are static requirements and aren't reachable
    /// directly on the `any ModuleDescriptor` existential; these instance
    /// forwarders go through the concrete type via `type(of:)` in one place.
    var idRaw: String { type(of: self).id.rawValue }
    var moduleMetadata: HelmContract.ModuleMetadata { type(of: self).metadata }
    var moduleCategory: HelmUI.ModuleCategory { type(of: self).category }
    var moduleTint: HelmUI.ModuleTint { type(of: self).tint }
    var moduleGlyph: HelmUI.ShellGlyph { type(of: self).glyph }
}
