import CryptoKit
import Foundation

extension InstalledReleaseHistory {
    /// Produced by the trusted installer from the exact ZIP and installed files.
    /// The publisher pin belongs to the monitor, never to the supplied receipt.
    struct Binding: Codable {
        let path, volume: String
        let bundleFileID: UInt64
        let version, sha256, appHash, helperHash: String
        let number: Int
    }

    // A replacement bundle gets its own stream. Retain the old high-water
    // mark even when the previous installation is restored from backup.
    static func file(volume: String, fileID: UInt64, hash: String) -> String {
        let identity = Data("\(volume):\(fileID):\(hash)".utf8)
        return "/private/var/db/com.helm.app.release-history-" + HexDigest.string(of: SHA256.hash(data: identity)) + ".json"
    }

    package static func file(for binding: Data) throws -> String {
        let bound = try JSONDecoder().decode(Binding.self, from: binding)
        return file(volume: bound.volume, fileID: bound.bundleFileID, hash: bound.appHash)
    }

    /// Signed independently of the publisher. The digest identifies the client
    /// status message, not the distribution manifest or a publication receipt.
    struct Witness: Codable {
        let purpose, candidate, statusDigest, sha256: String
        let readAt: Int

        func reading(now: Int) throws -> Reader.Reading {
            guard purpose == "com.helm.app.status-head.v1", readAt > 0, readAt <= now,
                  now - readAt <= 300 else { throw Reader.Refusal.freshness }
            return .init(digest: statusDigest, readAt: readAt)
        }
    }

    static func authenticated(_ bytes: Data, signature: Data, anchor: Data) throws -> Witness {
        guard bytes.count <= 1024, signature.count <= 80, anchor.count <= 512,
              let pem = String(data: anchor, encoding: .utf8),
              let key = try? P256.Signing.PublicKey(pemRepresentation: pem),
              let proof = try? P256.Signing.ECDSASignature(derRepresentation: signature),
              key.isValidSignature(proof, for: bytes) else { throw Reader.Refusal.envelope }
        let witness = try JSONDecoder().decode(Witness.self, from: bytes)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard try encoder.encode(witness) == bytes else { throw Reader.Refusal.envelope }
        return witness
    }

    package static func advance(previous: Data?, binding: Data, witness: Data, signature: Data,
                                anchor: Data, decisions: Data, now: Int) throws -> Data {
        let evidence = try authenticated(witness, signature: signature, anchor: anchor)
        let head = try evidence.reading(now: now)
        guard let publisher = Data(base64Encoded: "a4l3l7NkqiYSUWbIpWe/UmnMLb0FP4TM+ptT99YkrKA=")
        else { throw Reader.Refusal.identity }
        let decoder = JSONDecoder()
        let bound = try decoder.decode(Binding.self, from: binding)
        let lines = try decoder.decode([String].self, from: decisions)
        guard evidence.sha256 == bound.sha256,
              let last = lines.last, last.utf8.count <= 8192 else { throw Reader.Refusal.freshness }
        let parts = last.components(separatedBy: " ")
        guard parts.count == 3, let bytes = Data(base64Encoded: parts[1]) else { throw Reader.Refusal.envelope }
        // Untrusted until phase() verifies the entire signed chain below.
        let record = try decoder.decode(Reader.Decision.self, from: bytes)
        guard record.candidate == evidence.candidate else { throw Reader.Refusal.identity }
        let receipt = Reader.Receipt(candidate: record.candidate, commit: record.commit,
            buildIdentifier: record.buildIdentifier, sha256: bound.sha256,
            signer: HexDigest.string(of: SHA256.hash(data: publisher)), version: bound.version,
            number: bound.number, appHash: bound.appHash, helperHash: bound.helperHash)
        let installed = Reader.Installation(version: bound.version, number: bound.number,
            appHash: bound.appHash, helperHash: bound.helperHash, publisher: publisher)
        let old = try previous.map { try decoder.decode(Self.self, from: $0) }
        if let old {
            guard old.schema == 1, old.path == bound.path, old.volume == bound.volume,
                  old.bundleFileID == bound.bundleFileID, old.receipt == receipt,
                  !old.observations.isEmpty else { throw Reader.Refusal.installation }
        }
        let observation = Observation(lines: lines, head: head, checkedAt: now)
        func validated(_ observations: [Observation]) throws -> Self {
            let history = Self(schema: 1, path: bound.path, volume: bound.volume, bundleFileID: bound.bundleFileID,
                               receipt: receipt, observations: observations)
            _ = try history.phase(at: bound.path, volumeID: bound.volume, fileID: bound.bundleFileID,
                                  installation: installed, now: now)
            return history
        }
        let prior = old?.observations ?? []
        var next = try validated(prior + [observation])
        if let previous, let last = prior.last, last.head.digest == head.digest {
            if last.head.readAt == head.readAt { return previous }
            let refreshed = Observation(lines: last.lines, head: head, checkedAt: now)
            next = try validated(Array(prior.dropLast()) + [refreshed])
        }
        let data = try JSONEncoder().encode(next)
        guard data.count <= PropertyListFile.byteCeiling else { throw Reader.Refusal.persistence }
        return data
    }
}
