import Foundation
import os

/// What the app is doing, while it is doing it.
///
/// The memory trail says what a phase cost once it is over; a footprint with no
/// phase named against it can only be guessed at.
/// Architecture/DiagnosticsLog.md § The activity registry.
///
/// Written by engines, read by whoever asks, like `HelmLog`: a module publishes
/// what it is doing, and nothing here takes a command.
///
/// Also emits `os_signpost` intervals, so the same boundaries land on the
/// Instruments timeline beside the allocator's own. One call site, two readers;
/// a finer-grained signpost (per file, per chunk), if one is added, stays a
/// direct call and does not enter this registry, which is phase-level only.
public enum HelmActivity {

    public struct Running: Sendable, Equatable {
        public let label: String
        let started: Date
        public init(label: String, started: Date) {
            self.label = label
            self.started = started
        }
    }

    /// A leaked interval must not grow without bound: this is the mechanism for
    /// finding memory bugs and must not become one. Past the limit a phase runs
    /// unregistered rather than failing — the work matters more than the record.
    static let liveLimit = 64

    /// Equal labels can overlap and close in either order. An old task may
    /// also finish after a module was swept and started again.
    public struct Token: Hashable, Sendable {
        fileprivate let id = UUID()
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var live: [Token: Running] = [:]
    private static let signposts = OSLog(subsystem: AppBuild.releaseIdentifier, category: .pointsOfInterest)

    /// Runs `body` as a named phase. The `defer` closes the interval on every way
    /// out — return, throw, cancellation — which is the whole reason this is a
    /// scope and not a begin/end pair somebody has to remember to close.
    @discardableResult
    public static func phase<T>(_ label: String, _ body: () throws -> T) rethrows -> T {
        let id = OSSignpostID(log: signposts)
        let token = open(label, id)
        defer { close(label, id, token) }
        return try body()
    }

    /// The same, for a phase whose body is `async`. Same registry, same
    /// signposts, same `defer`.
    @discardableResult
    public static func phase<T>(_ label: String, _ body: () async throws -> T) async rethrows -> T {
        let id = OSSignpostID(log: signposts)
        let token = open(label, id)
        defer { close(label, id, token) }
        return try await body()
    }

    private static func open(_ label: String, _ id: OSSignpostID) -> Token {
        let token = begin(label)
        os_signpost(.begin, log: signposts, name: "phase", signpostID: id, "%{public}s", label)
        return token
    }

    private static func close(_ label: String, _ id: OSSignpostID, _ token: Token) {
        os_signpost(.end, log: signposts, name: "phase", signpostID: id, "%{public}s", label)
        end(token)
    }

    public static func begin(_ label: String) -> Token {
        let token = Token()
        lock.lock(); defer { lock.unlock() }
        if live.count < liveLimit {
            live[token] = Running(label: label, started: Date())
        }
        return token
    }

    public static func end(_ token: Token) { lock.withLock { live[token] = nil } }

    /// Everything a module had open, dropped with the module. `ModuleHost` owns
    /// the lifecycle, so it is the only place with standing to do this: a scan
    /// task can outlive the engine that started it.
    public static func sweep(module: String) {
        lock.lock(); defer { lock.unlock() }
        for (token, phase) in live where phase.label == module || phase.label.hasPrefix(module + ".") {
            live[token] = nil
        }
    }

    public static var running: [Running] { lock.withLock { Array(live.values) } }

    /// The phrase that goes after a memory reading.
    ///
    /// Oldest first, because a phase that has been running for forty minutes is
    /// the finding. Never timed out and never hidden for being too old — that
    /// would hide the one class of defect this exists to surface.
    /// `excluding` is the phase asking: its line already names it, and what is
    /// worth appending is what else ran beside it.
    ///
    /// «No phases running», not «nothing running»: an empty registry means no
    /// *named phase* is open. The SwiftUI render, a VPN refresh, the Layout tap,
    /// the update check and the trash sweep all run outside this registry, so
    /// the line must not call the app idle.
    static func describe(_ running: [Running], now: Date = Date(),
                                excluding label: String? = nil) -> String {
        var ordered = running.sorted { $0.started < $1.started }
        if let label, let index = ordered.lastIndex(where: { $0.label == label }) {
            ordered.remove(at: index)
        }
        guard !ordered.isEmpty else { return label == nil ? "no phases running" : "" }
        return ordered
            .map { "\($0.label) \(Int(now.timeIntervalSince($0.started))) s" }
            .joined(separator: ", ")
    }
}
