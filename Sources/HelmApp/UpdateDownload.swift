import Foundation
import HelmRuntime
import Network

/// Unknown includes the first reading after launch. A connection type (for
/// example Wi-Fi) alone says nothing about a data cap or Low Data Mode.
enum UpdateLink {
    case unknown, restricted, unrestricted

    static func reading(connected: Bool, expensive: Bool, constrained: Bool) -> Self {
        guard connected else { return .unknown }
        return expensive || constrained ? .restricted : .unrestricted
    }

    static func changes() -> AsyncStream<Self> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { output in
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { path in
                output.yield(reading(connected: path.status == .satisfied,
                                     expensive: path.isExpensive, constrained: path.isConstrained))
            }
            output.onTermination = { _ in monitor.cancel() }
            monitor.start(queue: DispatchQueue(label: "Helm.update.path"))
        }
    }
}

/// The request enforces the same policy across redirects and network changes
/// while the path monitor's next reading is still in flight.
struct UpdateDownload {
    let automatic: Bool

    func request(for url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue("Helm", forHTTPHeaderField: "User-Agent")
        request.allowsExpensiveNetworkAccess = !automatic
        request.allowsConstrainedNetworkAccess = !automatic
        return request
    }

    static let maximumAutomaticBytes: Int64 = 256 * 1024 * 1024

    func accepts(written: Int64, expected: Int64) -> Bool {
        !automatic || (written <= Self.maximumAutomaticBytes && expected <= Self.maximumAutomaticBytes)
    }

    /// The publisher binds the initial GitHub URL. A redirect can select
    /// only the HTTPS asset origin. Rebuild the GET without credentials.
    func redirect(to url: URL) -> URLRequest? {
        guard url.scheme == "https", url.user == nil, url.password == nil,
              url.port == nil || url.port == 443, let host = url.host,
              ["release-assets.githubusercontent.com", "objects.githubusercontent.com"].contains(host)
        else { return nil }
        return request(for: url)
    }

    @MainActor
    func fetch(_ request: URLRequest, configuration: URLSessionConfiguration = .ephemeral,
               report: (Progress) -> Void) async throws -> (Package, URLResponse) {
        try Task.checkCancellation()
        let (stream, output) = AsyncThrowingStream<(Package, URLResponse), Error>.makeStream()
        configuration.urlCredentialStorage = nil
        configuration.httpCookieStorage = nil
        configuration.allowsExpensiveNetworkAccess = !automatic
        configuration.allowsConstrainedNetworkAccess = !automatic
        configuration.timeoutIntervalForResource = 15 * 60
        let session = URLSession(configuration: configuration, delegate: Receiver(self, output), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let task = session.downloadTask(with: request)
        report(task.progress)
        task.resume()
        for try await result in stream { return result }
        throw CancellationError()
    }

    private final class Receiver: NSObject, URLSessionDownloadDelegate {
        typealias Output = AsyncThrowingStream<(Package, URLResponse), Error>.Continuation
        let policy: UpdateDownload
        let output: Output

        init(_ policy: UpdateDownload, _ output: Output) {
            self.policy = policy
            self.output = output
        }

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? {
            guard let url = request.url, let accepted = policy.redirect(to: url) else {
                task.cancel()
                return nil
            }
            return accepted
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                        didWriteData bytesWritten: Int64, totalBytesWritten written: Int64,
                        totalBytesExpectedToWrite expected: Int64) {
            if !policy.accepts(written: written, expected: expected) {
                output.finish(throwing: URLError(.dataLengthExceedsMaximum))
                downloadTask.cancel()
            }
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                        didFinishDownloadingTo location: URL) {
            do {
                guard let response = downloadTask.response,
                      let size = try location.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                      policy.accepts(written: Int64(size), expected: response.expectedContentLength)
                else { throw URLError(.dataLengthExceedsMaximum) }
                let destination = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try FileManager.default.moveItem(at: location, to: destination)
                output.yield((Package(destination), response))
            } catch {
                output.finish(throwing: error)
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            output.finish(throwing: error)
        }
    }

    /// The caller owns the temporary file, including on cancellation after the
    /// last byte. The offer pins its identity. Rehash on use, never persist a
    /// trusted path in settings.
    final class Package: Sendable {
        let url: URL
        init(_ url: URL) { self.url = url }
        deinit { try? FileManager.default.removeItem(at: url) }
    }
}

struct UpdateSchedule {
    let channel: UpdateCheck.Channel

    var interval: TimeInterval {
        switch channel {
        case .dev: 2 * 3600
        case .beta: 6 * 3600
        case .stable: 24 * 3600
        }
    }

    func due(lastCheck: Int, now: Date) -> Bool {
        guard let last = UpdateCheck.lastChecked(stored: lastCheck, now: now) else { return true }
        return now.timeIntervalSince(last) >= interval
    }
}
