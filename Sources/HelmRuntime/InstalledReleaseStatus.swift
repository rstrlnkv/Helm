import CryptoKit
import Foundation

/// Migration reader for an installed release candidate. There is deliberately no
/// default receipt source, journal, network request, feed selection or installer.
/// Existing installations cannot supply these proofs and keep their current path.
struct InstalledReleaseStatus {
    enum Phase: String, Codable {
        case candidate = "RC", stable = "STABLE"

        var badge: String? { self == .candidate ? "RC" : nil }
    }

    /// The installer must attest these fields together after verifying the
    /// original ZIP and its contents. The running app cannot recreate the ZIP.
    struct Receipt: Codable, Equatable {
        let candidate, commit, buildIdentifier, sha256, signer: String
        let version: String
        let number: Int
        let appHash, helperHash: String
    }

    struct Checkpoint: Codable, Equatable {
        let line: String
        let readAt: Int
        let confirmed: Bool
    }

    /// The host must authenticate the entire checkpoint and protect it against
    /// rollback. Missing state requires recovery from revision 1. Unavailable
    /// storage and a failed atomic compare-and-swap must throw.
    protocol Journal {
        func load(for candidate: String) throws -> Checkpoint?
        func replace(for candidate: String, expected: Checkpoint?, with checkpoint: Checkpoint) throws
    }

    /// The monitor independently authenticates the active head and the time it
    /// read it. Neither value can come from the release body or the local clock.
    struct Reading: Codable {
        let digest: String
        let readAt: Int
    }

    struct Installation {
        let version: String
        let number: Int
        let appHash, helperHash: String
        let publisher: Data

        /// Blocking signature verification belongs off the UI thread. A local
        /// re-sign, mismatched helper, absent RC marker or unreadable bundle
        /// cannot stand in for the installation the receipt identifies.
        static func current() -> Installation? {
            let app = Bundle.main.bundleURL
            guard AppBuild.takesPublishedBuilds, AppBuild.packagedChannel == "RC",
                  let helper = AppBuild.launchpadHelperURL, let version = AppBuild.shortVersion,
                  let number = AppBuild.buildNumber.flatMap(Int.init),
                  let key = Bundle.main.object(forInfoDictionaryKey: "HelmUpdatePublicKey") as? String,
                  let publisher = Data(base64Encoded: key),
                  PropertyListFile.infoPlist(ofBundleAt: helper)?["HelmParentBundleID"] as? String == AppBuild.releaseIdentifier
            else { return nil }

            func fingerprint(_ url: URL, _ id: String) -> String? {
                guard url.resolvingSymlinksInPath().standardizedFileURL == url.standardizedFileURL,
                      let info = PropertyListFile.infoPlist(ofBundleAt: url),
                      info["CFBundleIdentifier"] as? String == id,
                      info["CFBundleVersion"] as? String == String(number),
                      info["CFBundleShortVersionString"] as? String == version,
                      let hash = CodeIdentity.cdhash(ofBundleAt: url),
                      CodeIdentity.hasAdHocSignature(at: url),
                      CodeIdentity.of(bundleAt: url) == CodeIdentity(signingID: id, teamID: nil),
                      HelmProcess.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", url.path]).status == 0,
                      CodeIdentity.cdhash(ofBundleAt: url) == hash
                else { return nil }
                return hash
            }
            guard let appHash = fingerprint(app, AppBuild.releaseIdentifier),
                  let helperHash = fingerprint(helper, AppBuild.launchpadHelperIdentifier)
            else { return nil }
            return Installation(version: version, number: number, appHash: appHash,
                                helperHash: helperHash, publisher: publisher)
        }
    }

    enum Refusal: Error {
        case installation, envelope, identity, history, freshness, persistence
    }

    struct Decision: Codable {
        enum Action: String, Codable { case offer, close, revoke }

        let action: Action
        let asset: String
        let audience: [String]
        let buildIdentifier, candidate, commit: String
        let expires: Int
        let family: String
        let issued, number: Int
        let phase: Phase
        let platform, previous, repository: String
        let revision, schema: Int
        let sha256, signer, tag, version: String
    }

    private let receipt: Receipt
    private let journal: Journal
    private let measure: () -> Installation?

    init(receipt: Receipt, journal: Journal, measure: @escaping () -> Installation? = Installation.current) {
        self.receipt = receipt
        self.journal = journal
        self.measure = measure
    }

    private func installation() throws -> Installation {
        func hex(_ s: String, length: Int) -> Bool {
            s.utf8.count == length && s.allSatisfy { $0.isASCII && $0.isHexDigit && !$0.isUppercase }
        }
        guard let app = measure(), app.number > 0, UpdateVersion.base(app.version) != nil,
              app.number == receipt.number, app.version == receipt.version,
              hex(app.appHash, length: 40), app.appHash == receipt.appHash,
              hex(app.helperHash, length: 40), app.helperHash == receipt.helperHash,
              hex(receipt.commit, length: 40), hex(receipt.candidate, length: 64),
              hex(receipt.sha256, length: 64), !receipt.buildIdentifier.isEmpty,
              app.publisher.count == 32, HexDigest.string(of: SHA256.hash(data: app.publisher)) == receipt.signer
        else { throw Refusal.installation }
        return app
    }

    private func verify(_ line: String, for app: Installation) throws -> (Decision, String) {
        guard line.utf8.count <= 8192 else { throw Refusal.envelope }
        let fields = line.components(separatedBy: " ")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard fields.count == 3, fields[0] == "release-status-v1",
              let bytes = Data(base64Encoded: fields[1]), bytes.base64EncodedString() == fields[1],
              let sig = Data(base64Encoded: fields[2]), sig.base64EncodedString() == fields[2],
              UpdateManifest.verify(bytes, signature: sig, publicKey: app.publisher),
              bytes.allSatisfy({ $0 < 128 }),
              let d = try? JSONDecoder().decode(Decision.self, from: bytes),
              (try? encoder.encode(d)) == bytes, d.schema == 1
        else { throw Refusal.envelope }

        let rc = d.phase == .candidate
        guard d.platform == "macos", d.family == AppBuild.releaseIdentifier,
              d.repository == UpdateManifest.repositoryName, d.candidate == receipt.candidate,
              d.commit == receipt.commit, d.signer == receipt.signer, d.sha256 == receipt.sha256,
              d.version == app.version, d.number == app.number, d.buildIdentifier == receipt.buildIdentifier,
              d.asset == "Helm-\(app.version).zip",
              d.tag == (rc ? "v\(app.version)-rc.\(app.number)" : "v\(app.version)"),
              d.audience == (rc ? ["DEV", "BETA"] : ["DEV", "BETA", "STABLE"])
        else { throw Refusal.identity }
        guard d.revision > 0, d.issued > 0, d.expires > d.issued, d.expires - d.issued <= 90 * 86400
        else { throw Refusal.freshness }
        return (d, HexDigest.string(of: SHA256.hash(data: bytes)))
    }

    private func restore(_ stored: Checkpoint, for app: Installation) throws -> (Decision, String) {
        let (d, digest) = try verify(stored.line, for: app)
        guard d.issued <= stored.readAt, stored.readAt < d.expires,
              !stored.confirmed || d.phase == .stable,
              d.phase != .stable || d.action != .offer || stored.confirmed
        else { throw Refusal.persistence }
        return (d, digest)
    }

    /// Offline the previous verified phase survives offer expiry. On a
    /// verification error the caller must keep the original candidate label.
    func offline() throws -> Phase {
        let app = try installation()
        guard let stored = try journal.load(for: receipt.candidate) else { return .candidate }
        _ = try restore(stored, for: app)
        return stored.confirmed ? .stable : .candidate
    }

    /// Accept a contiguous suffix, an exact repeat or the full chain after
    /// state loss. Commit the new high-water mark before returning the phase.
    func reconcile(_ incoming: [String], head: Reading, now: Int) throws -> Phase {
        let app = try installation()
        let stored = try journal.load(for: receipt.candidate)
        let anchor = try stored.map { try restore($0, for: app) }
        var prior = anchor
        var checkPrefix = false
        guard let line = incoming.last else { throw Refusal.history }
        for (index, item) in incoming.enumerated() {
            let (d, digest) = try verify(item, for: app)
            if let (checkpoint, fingerprint) = anchor {
                if index == 0 && d.revision == 1 {
                    prior = nil
                    checkPrefix = true
                }
                if d.revision == checkpoint.revision {
                    guard digest == fingerprint else { throw Refusal.history }
                    checkPrefix = false
                }
            }
            if let (last, fingerprint) = prior {
                if d.revision == last.revision && digest == fingerprint { continue }
                guard d.revision - 1 == last.revision, d.previous == fingerprint,
                      d.issued >= last.issued, last.action != .revoke,
                      last.phase != .stable || d.phase == .stable,
                      last.action != .close || d.action != .offer || last.phase != d.phase
                else { throw Refusal.history }
            } else {
                guard d.revision == 1, d.previous == String(repeating: "0", count: 64),
                      d.phase == .candidate, d.action == .offer
                else { throw Refusal.history }
            }
            prior = (d, digest)
        }
        guard !checkPrefix, let (last, digest) = prior, head.digest == digest,
              head.readAt >= last.issued, head.readAt >= (stored?.readAt ?? 0),
              head.readAt <= now, now - head.readAt <= 300, now < last.expires
        else { throw Refusal.freshness }

        // A historical Stable offer that the installed reader never observed
        // live cannot confer Stable through a subsequent closure or revocation.
        let confirmed = stored?.confirmed == true || (last.phase == .stable && last.action == .offer)
        let next = Checkpoint(line: line, readAt: head.readAt, confirmed: confirmed)
        if next != stored {
            try journal.replace(for: receipt.candidate, expected: stored, with: next)
            guard try journal.load(for: receipt.candidate) == next else { throw Refusal.persistence }
        }
        return confirmed ? .stable : .candidate
    }
}
