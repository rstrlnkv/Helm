import CryptoKit
import Foundation

/// A publisher signs the exact JSON bytes. Never reconstruct them from display text.
public struct UpdateManifest: Codable, Equatable, Sendable {
    public let schema: Int
    public let repository, commit, tag, platform, bundleID, helperID, signatureKind: String
    public let version: String
    public let phase: UpdateCheck.Channel
    public let build: Int
    public let asset, sha256: String

    public struct Distribution: Codable, Equatable, Sendable {
        public let revision, issued, expires: Int
        public let withdrawn: Bool
        public let audience: [UpdateCheck.Channel]
    }
    public var distribution: Distribution? = nil

    public static let repositoryName = "rstrlnkv/Helm"

    var valid: Bool {
        switch schema {
        case 1: guard distribution == nil else { return false }
        case 2:
            guard let d = distribution, d.revision > 0, d.issued > 0,
                  d.expires > d.issued, d.expires - d.issued <= 90 * 86400,
                  d.audience == UpdateCheck.Channel.allCases.filter({ $0.includes(phase) })
            else { return false }
        default: return false
        }
        guard repository == Self.repositoryName, platform == "macOS",
              bundleID == AppBuild.releaseIdentifier, helperID == AppBuild.launchpadHelperIdentifier,
              signatureKind == "adhoc", build > 0, UpdateVersion.base(version) != nil,
              asset == "Helm-\(version).zip", ReleaseDigest.isHexDigest(sha256),
              commit.utf8.count == 40, commit.allSatisfy({ $0.isASCII && $0.isHexDigit && !$0.isUppercase })
        else { return false }
        let prefix = "v" + version
        switch phase {
        case .stable: return tag == prefix
        case .beta: return tag == "\(prefix)-beta.\(build)" || tag == "\(prefix).BETA.\(build)"
        case .dev: return tag == "\(prefix)-alpha.\(build)" || tag == "\(prefix).DEV.\(build)"
        }
    }

    public func eligible(over version: String, build: Int?, phase: UpdateCheck.Channel,
                         feed: UpdateCheck.Channel) -> Bool {
        guard valid, feed.includes(self.phase), let build, build > 0, self.build > build,
              let current = UpdateVersion.base(version), let candidate = UpdateVersion.base(self.version)
        else { return false }
        if current != candidate { return current.lexicographicallyPrecedes(candidate) }
        return self.phase.rank > phase.rank || (self.phase == phase && phase != .stable)
    }

    public func newer(than other: Self) -> Bool {
        UpdateVersion.ranksAboveInMixedFeed(tag, other.tag)
    }

    public static func verify(_ data: Data, signature: Data, publicKey: Data) -> Bool {
        guard let key = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey) else { return false }
        return key.isValidSignature(signature, for: data)
    }

    public var page: String { "https://github.com/\(repository)/releases/tag/\(tag)" }
    public var download: String { "https://github.com/\(repository)/releases/download/\(tag)/\(asset)" }
}

extension UpdateCheck {
    private struct Published: Decodable {
        struct Asset: Decodable {
            let name, browser_download_url: String
            let digest: String?
        }
        let tag_name, html_url, body: String
        let draft, prerelease: Bool
        let assets: [Asset]
    }

    /// Drop bad records independently. A missing or untrusted manifest must never
    /// fall back to accepting arbitrary release notes as update authority.
    public static func manifests(_ data: Data, publicKey: Data) throws -> [UpdateManifest] {
        // V1 is only used by the legacy test fixtures. It has no freshness evidence.
        try manifests(data) { UpdateManifest.verify($0, signature: $1, publicKey: publicKey) }
            .filter { $0.schema == 2 }
    }

    static func manifests(_ data: Data, verify: (Data, Data) -> Bool) throws -> [UpdateManifest] {
        guard let rows = try JSONSerialization.jsonObject(with: data) as? [Any] else {
            throw URLError(.cannotParseResponse)
        }
        let decoder = JSONDecoder()
        return rows.compactMap { row -> UpdateManifest? in
            guard JSONSerialization.isValidJSONObject(row),
                  let bytes = try? JSONSerialization.data(withJSONObject: row),
                  let r = try? decoder.decode(Published.self, from: bytes), !r.draft else { return nil }
            let lines = r.body.split(whereSeparator: \.isNewline).filter { $0.hasPrefix("helm-update-") }
            guard lines.count == 1, let line = lines.first else { return nil }
            let fields = line.split(separator: " ")
            guard fields.count == 3, let json = Data(base64Encoded: String(fields[1])),
                  let sig = Data(base64Encoded: String(fields[2])), verify(json, sig),
                  let m = try? decoder.decode(UpdateManifest.self, from: json), m.valid, fields[0] == "helm-update-v\(m.schema)",
                  r.tag_name == m.tag, r.html_url == m.page, r.prerelease == (m.phase != .stable),
                  ReleaseDigest.parse(notes: r.body, asset: m.asset) == m.sha256 else { return nil }
            let matches = r.assets.filter { $0.name == m.asset }
            guard matches.count == 1, let zip = matches.first, zip.browser_download_url == m.download,
                  zip.digest == nil || zip.digest == "sha256:" + m.sha256 else { return nil }
            return m
        }
    }
}

extension UpdateManifest {
    /// Each immutable tag has its own distribution stream. A withdrawal or
    /// expiry still supersedes older revisions, including after a restart.
    @MainActor
    public func current(in store: NamespacedStore, now: Int = Int(Date().timeIntervalSince1970)) -> Bool {
        guard valid, let d = distribution, d.issued <= now else { return false }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let bytes = try? encoder.encode(self) else { return false }
        let digest = HexDigest.string(of: SHA256.hash(data: bytes))
        let key = "distribution." + tag
        let stamp = [String(d.revision), digest, sha256, commit, String(build)]
        if let prior = store.object(key) {
            guard let saved = prior as? [String], saved.count == stamp.count,
                  let revision = Int(saved[0]), revision <= d.revision,
                  saved.dropFirst(2) == stamp.dropFirst(2),
                  revision != d.revision || saved == stamp else { return false }
        }
        store.set(stamp, for: key)
        return !d.withdrawn && now < d.expires && store.object(key) as? [String] == stamp
    }
}
