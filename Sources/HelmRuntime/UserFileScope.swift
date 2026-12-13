import Foundation

/// What the basket is allowed to hold. The ring happily shows system storage,
/// but nothing there may be trashed: removing it breaks the machine, and the
/// module's whole value is that it is safe to poke around in.
public enum UserFileScope {
    static let protectedPrefixes = [
        "/System", "/Library/Apple", "/usr", "/bin", "/sbin", "/private/var/db",
        "/Volumes/Recovery", "/cores", "/opt/homebrew/Cellar",
    ]

    private static let homePath = FileManager.default.homeDirectoryForCurrentUser.path

    private static let protected = protectedPrefixes.map(PathCanonical.components)
    private static let home = PathCanonical.components(of: homePath)

    public static func isRemovable(_ rawPath: String) -> Bool {
        guard let name = PathCanonical.removalName(rawPath) else { return false }
        return allows(name)
    }

    private static func allows(_ path: String) -> Bool {
        let parts = PathCanonical.components(of: path)
        guard parts.count > 1 else { return false }

        // Match whole components in either spelling of /private, including
        // case variants on a case-insensitive volume.
        let bare = parts[0].compare("private", options: .caseInsensitive) == .orderedSame
            ? Array(parts.dropFirst()) : parts
        guard bare.count > 1,
              bare.count != 2 || bare[0].compare("Volumes", options: .caseInsensitive) != .orderedSame,
              parts.count != home.count || !PathCanonical.atOrBelow(parts, home),
              bare.count != home.count || !PathCanonical.atOrBelow(bare, home) else { return false }
        let long: [Substring] = ["private"] + bare
        return !protected.contains {
            PathCanonical.atOrBelow(bare, $0) || PathCanonical.atOrBelow(long, $0)
        }
    }

    package static func approve(_ paths: [String]) -> (allowed: [RemovalTarget], refused: [String]) {
        RemovalTarget.approve(paths, where: allows)
    }

    /// Splits a batch into what may be trashed and what may not, so the caller
    /// reports the refusals instead of silently dropping them. Same shape as
    /// `RemovableScope.partition`, which guards a different question: that one
    /// asks what belongs to an app, this one what belongs to the user.
    public static func partition(_ paths: [String]) -> (allowed: [String], refused: [String]) {
        var allowed: [String] = [], refused: [String] = []
        for path in paths {
            if isRemovable(path) { allowed.append(path) } else { refused.append(path) }
        }
        return (allowed, refused)
    }
}
