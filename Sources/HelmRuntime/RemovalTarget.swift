import Foundation

/// A scope decision travels with the directory entry it covered. The caller
/// keeps its spelling for results. Only the resolved name reaches the move.
package struct RemovalTarget: Sendable {
    package let path: String
    package let name: String
    let item: PathCanonical.FileIdentity?
    private let parent: PathCanonical.AncestryIdentity?

    private init(path: String, name: String) {
        self.path = path
        self.name = name
        self.item = PathCanonical.identity(of: path)
        self.parent = PathCanonical.ancestryIdentity(of: name)
    }

    static func approve(_ paths: [String], where permits: (String) -> Bool)
        -> (allowed: [RemovalTarget], refused: [String]) {
        var allowed: [RemovalTarget] = []
        var refused: [String] = []
        for raw in paths {
            let path = PathCanonical.withoutTrailingSeparators(raw)
            guard let name = PathCanonical.removalName(path), permits(name) else {
                refused.append(raw)
                continue
            }
            allowed.append(RemovalTarget(path: path, name: name))
        }
        return (allowed, refused)
    }

    /// Ask again after any weighing or duplicate verification. A symlink
    /// at the leaf is the item itself, never a request to move its target.
    func stillMatches() -> Bool {
        guard let item, let parent, let current = PathCanonical.removalName(path),
              current.utf8.elementsEqual(name.utf8),
              PathCanonical.ancestryIdentity(of: name) == parent,
              PathCanonical.identity(of: path) == item else { return false }
        return PathCanonical.identity(of: name) == item
    }
}
