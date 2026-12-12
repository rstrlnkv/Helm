import Foundation

/// Pure semantic-version comparison for the GitHub update check, including
/// dev-channel prereleases ("0.7.0-dev.2"): a prerelease sorts BELOW its own
/// release but above every earlier version. The build-tag form
/// ("v0.11.1.BETA.1620", versioning.md rule 6) names a build: on an equal
/// X.Y.Z it is read against the running build number.
public enum UpdateVersion {
    /// "v1.2.3" / "1.2" → [1, 2, 3]; anything from a "-" suffix on is dropped.
    static func parse(_ s: String) -> [Int] {
        let trimmed = withoutV(s)
        // "", "v" and "-" split into nothing: an empty core, which is not newer than any version that has one.
        let core = trimmed.split(separator: "-", maxSplits: 1).first ?? ""
        return core.split(separator: ".").map { Int($0.prefix(while: \.isNumber)) ?? 0 }
    }

    /// The prerelease ordinal: nil for a final release, otherwise the trailing
    /// number ("0.7.0-dev.2" → 2, "0.7.0-dev" → 0).
    static func prereleaseOrdinal(_ s: String) -> Int? {
        let parts = s.split(separator: "-", maxSplits: 1)
        guard parts.count == 2 else { return nil }
        let digits = parts[1].split(whereSeparator: { !$0.isNumber }).last
        return digits.flatMap { Int($0) } ?? 0
    }

    /// "v0.11.1.BETA.1620" → ([0, 11, 1], 1620); nil for every other spelling,
    /// a signed number ("-5", "+5") included: `Int` reads both.
    /// The tag form of versioning.md rule 6: the number after DEV / BETA is a
    /// build number, not a fifth version part, which `parse` would make it.
    public static func buildTag(_ s: String) -> (core: [Int], build: Int)? {
        let parts = withoutV(s)
            .split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 5, ["DEV", "BETA"].contains(parts[3]), let build = unsigned(parts[4])
        else { return nil }
        let core = parts[0..<3].compactMap(unsigned)
        return core.count == 3 ? (core, build) : nil
    }

    public enum PrereleaseChannel: String, Sendable {
        case dev = "DEV"
        case beta = "BETA"

        var precedence: Int { self == .dev ? 0 : 1 }
    }

    // Reserve these labels even when the rest is invalid, so a malformed new
    // tag cannot fall through to the permissive historical parser.
    private static func prereleaseChannel(_ s: String) -> PrereleaseChannel? {
        guard let dash = s.firstIndex(of: "-") else { return nil }
        let label = s[s.index(after: dash)...].prefix { $0 != "." && $0 != "+" && $0 != "-" }
        switch label.lowercased() {
        case "alpha": return .dev
        case "beta": return .beta
        default: return nil
        }
    }

    public static func isCanonicalPrereleaseFamily(_ s: String) -> Bool {
        prereleaseChannel(s) != nil
    }

    /// The upcoming SemVer transport maps to a bare short version and an
    /// independent bundle number. Historical tags continue to use buildTag.
    public static func canonicalPrerelease(_ s: String) -> (version: String, core: [Int], build: Int, channel: PrereleaseChannel)? {
        let parts = s.split(separator: "-", omittingEmptySubsequences: false)
        guard s.hasPrefix("v"), parts.count == 2, let channel = prereleaseChannel(s) else { return nil }
        let identifiers = parts[1].split(separator: ".", omittingEmptySubsequences: false)
        guard identifiers.count == 2, identifiers[0] == (channel == .dev ? "alpha" : "beta"),
              let build = canonicalNumber(identifiers[1]) else { return nil }
        let version = parts[0].dropFirst()
        let components = version.split(separator: ".", omittingEmptySubsequences: false)
        let core = components.compactMap(canonicalNumber)
        guard components.count == 3, core.count == 3 else { return nil }
        return (String(version), core, build, channel)
    }

    private static func canonicalNumber(_ s: Substring) -> Int? {
        guard let first = s.utf8.first, first != 48 || s.utf8.count == 1,
              s.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return Int(s)
    }

    private static func withoutV(_ s: String) -> String {
        s.hasPrefix("v") || s.hasPrefix("V") ? String(s.dropFirst()) : s
    }

    private static func unsigned(_ s: Substring) -> Int? {
        s.allSatisfy(\.isNumber) ? Int(s) : nil
    }

    /// -1, 0, 1 for two numeric cores, a missing part reading as 0.
    private static func compare(_ a: [Int], _ b: [Int]) -> Int {
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x > y ? 1 : -1 }
        }
        return 0
    }

    /// True when `latest` is a strictly higher version than `current`.
    ///
    /// `currentBuild` is the running build number (CFBundleVersion, which
    /// `Scripts/package-app.sh` writes as `git rev-list --count HEAD`). A build
    /// tag (`vX.Y.Z.BETA.<build>`) names a build, so on an equal X.Y.Z with the
    /// build known, `tag.build > currentBuild` decides, whatever suffix the
    /// running version has. With the build unknown (nil), a running old-form
    /// prerelease (`-dev.N`) is offered the tag and a running bare X.Y.Z is
    /// not, so a tag that may be the running build is not offered on every check.
    static func isNewer(_ latest: String, than current: String, currentBuild: Int? = nil) -> Bool {
        if let tag = buildTag(latest) {
            if let other = buildTag(current) {
                let c = compare(tag.core, other.core)
                return c != 0 ? c > 0 : tag.build > other.build
            }
            let c = compare(tag.core, parse(current))
            if c != 0 { return c > 0 }
            if let build = currentBuild { return tag.build > build }
            return prereleaseOrdinal(current) != nil
        }
        if let other = buildTag(current) {
            // The list picker's branch: an old-form tag never beats a build tag of the same core.
            return compare(parse(latest), other.core) > 0
        }
        let a = parse(latest), b = parse(current)
        let c = compare(a, b)
        if c != 0 { return c > 0 }
        // Same numeric core: a final release beats a prerelease; two
        // prereleases compare by ordinal.
        switch (prereleaseOrdinal(latest), prereleaseOrdinal(current)) {
        case (nil, nil): return false
        case (nil, _?): return true       // 0.7.0 > 0.7.0-dev.3
        case (_?, nil): return false      // 0.7.0-dev.3 < 0.7.0
        case (let x?, let y?): return x > y
        }
    }

    /// A total order for the list picker: `isNewer`, and where it says neither
    /// is newer, a build tag above a bare tag of the same core (`isNewer`
    /// already ranks it above `-dev.N`), so the pick does not depend on the
    /// order of the list.
    static func ranksAbove(_ a: String, _ b: String) -> Bool {
        if isNewer(a, than: b) { return true }
        if isNewer(b, than: a) { return false }
        return buildTag(a) != nil && buildTag(b) == nil
    }

    /// Apply SemVer precedence throughout a mixed list. Pairwise switching
    /// would create a cycle because the old dotted form outranks a bare tag.
    static func ranksAboveInMixedFeed(_ a: String, _ b: String) -> Bool {
        let first = mixedRank(a), second = mixedRank(b)
        let order = compare(first.core, second.core)
        return order == 0 ? first.suffix > second.suffix : order > 0
    }

    private static func mixedRank(_ s: String) -> (core: [Int], suffix: (Int, Int, Int, Int)) {
        if let tag = canonicalPrerelease(s) {
            return (tag.core, (tag.channel.precedence, 1, tag.build, 1))
        }
        if let tag = buildTag(s) {
            let channel: PrereleaseChannel = s.contains(".BETA.") ? .beta : .dev
            return (tag.core, (channel.precedence, 1, tag.build, 0))
        }
        if let ordinal = prereleaseOrdinal(s) {
            return (parse(s), (0, 0, ordinal, 0))
        }
        return (parse(s), (2, 0, 0, 0))
    }

    /// Eligibility is separate from semantic ordering. A different core
    /// cannot authorize a reused or lower bundle number.
    static func canOfferCanonical(_ s: String, over current: String, build: Int?, channel: String?) -> Bool {
        guard let tag = canonicalPrerelease(s), let build, build >= 0, tag.build > build else { return false }
        let order = compare(tag.core, parse(current))
        if order != 0 { return order > 0 }
        guard let channel, let running = PrereleaseChannel(rawValue: channel) else { return false }
        return tag.channel.precedence >= running.precedence
    }
}
extension UpdateVersion {
    public static func precedes(_ first: String, _ second: String) -> Bool {
        guard let a = base(first), let b = base(second) else { return false }
        return a.lexicographicallyPrecedes(b)
    }

    static func base(_ value: String) -> [Int]? {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { Int($0) }
        guard numbers.count == 3, numbers.allSatisfy({ $0 >= 0 }),
              numbers.map(String.init).joined(separator: ".") == value else { return nil }
        return numbers
    }
}
