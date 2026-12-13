import Foundation
import CryptoKit

/// Legacy digest lines remain readable by deployed clients. The authenticated
/// reader additionally binds the exact asset and digest to a publisher signature.
public enum ReleaseDigest {
    /// Finds the digest published for `asset`, in the line the release notes
    /// carry — `sha256 Helm-0.7.1-dev.10.zip 3f9a…`, which `Scripts/make-zip.sh`
    /// and `Scripts/make-dmg.sh` print. Case-insensitive on the hex,
    /// exact on the file name — a digest for a different asset is not a digest
    /// for this one.
    public static func parse(notes: String, asset: String) -> String? {
        for raw in notes.split(whereSeparator: \.isNewline) {
            let fields = raw.split(whereSeparator: \.isWhitespace).map(String.init)
            guard fields.count >= 3,
                  fields[0].lowercased() == "sha256",
                  fields[1] == asset else { continue }
            let hex = fields[2].lowercased()
            guard isHexDigest(hex) else { continue }
            return hex
        }
        return nil
    }

    /// 64 lowercase hex characters and nothing else: a truncated or decorated
    /// digest must not compare equal to anything.
    static func isHexDigest(_ value: String) -> Bool {
        value.count == 64 && value.allSatisfy { $0.isHexDigit && !$0.isUppercase }
    }

    /// Streams the file rather than reading it whole: a release zip is tens of
    /// megabytes and this runs while the app is up.
    ///
    /// The pool goes **inside** the loop, not around it. `FileHandle.read`
    /// returns an autoreleased `Data`, so without one every slice ever read
    /// stays alive until the whole call returns and the footprint tracks the
    /// volume read rather than what is kept, in a loop that is not even
    /// parallel (Architecture/ModulePattern.md § Bulk reads).
    static func sha256(ofFileAt url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            // Read and update inside the pool, hand only a verdict back out,
            // so the slice never outlives the iteration that read it.
            let more: Bool = try autoreleasepool {
                guard let data = try handle.read(upToCount: 1 << 20), !data.isEmpty else {
                    return false
                }
                hasher.update(data: data)
                return true
            }
            if !more { break }
        }
        return HexDigest.string(of: hasher.finalize())
    }

    /// Constant-time in the sense that matters here: both are fixed-length hex
    /// we produced ourselves, so a plain comparison leaks nothing useful.
    public static func matches(fileAt url: URL, expected: String) -> Bool {
        guard isHexDigest(expected.lowercased()),
              let actual = try? sha256(ofFileAt: url) else { return false }
        return actual == expected.lowercased()
    }
}
