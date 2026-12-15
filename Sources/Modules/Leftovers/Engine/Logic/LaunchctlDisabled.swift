import Foundation

/// Turning a login item off without deleting it.
///
/// macOS keeps a per-user list of disabled launchd labels — the same one the
/// system's own Login Items switches write. Using it means Helm changes
/// nothing on disk, the choice survives a reboot, and the user can undo it
/// here or in System Settings. The alternative, moving someone's plist
/// somewhere else, is a change they cannot see and we cannot promise to undo.
enum LaunchctlDisabled {
    /// Labels currently switched off, from `launchctl print-disabled gui/<uid>`:
    ///     "com.acme.helper" => disabled
    static func parse(_ output: String) -> Set<String> {
        var disabled: Set<String> = []
        for line in output.split(separator: "\n") {
            // The label itself may contain the words "=> disabled".
            guard let start = line.firstIndex(of: "\""),
                  let end = line[line.index(after: start)...].firstIndex(of: "\""),
                  line[line.index(after: end)...].split(whereSeparator: \.isWhitespace) == ["=>", "disabled"]
            else { continue }
            disabled.insert(String(line[line.index(after: start)..<end]))
        }
        return disabled
    }
}
