import AppKit
import Foundation
import HelmRuntime
import HelmAppStrings

/// Checks the subscribed feed. Only an explicit install action can hand over a bundle.
@MainActor final class UpdateService: ObservableObject {
    static let shared = UpdateService(guardOfDownloads: SettingGuard(keys: SettingsSealKey.overScanSettings))

    struct Release: Equatable {
        let version: String
        let pageURL: URL
        let zipURL: URL?        // installable asset for the in-app updater
        let downloadURL: URL?   // manual asset (.dmg) or page, for the fallback link
        let notes: String
        var manifest: UpdateManifest?
    }

    enum InstallState: Equatable {
        case idle, downloading, installing, failed
        /// The download is not what the release published. Unlike a network
        /// error, it is a reason not to press Retry.
        case digestMismatch
    }

    /// What the card has to say beyond the three published facts above it.
    ///
    /// An enum, so the writer and the reader cannot disagree on a spelling.
    /// "Ahead" and "available" are not notes: `aheadOfChannel` and `available`
    /// already carry them.
    enum Note: Equatable {
        case upToDate
        case checkFailed
        /// The release published no digest for its asset, or no installable
        /// asset at all: the browser was opened and nothing was swapped.
        case manualInstall
        /// This build is not the one a release replaces — its identifier was
        /// rewritten after signing, as `Scripts/package-dev.sh` does — so no
        /// published bundle can stand at its address. Kept apart from
        /// `manualInstall`: that sentence names a release that published no
        /// checksum, which says nothing true about this copy of Helm.
        case cannotReplaceItself
    }

    /// Settable from the module so a test can stand an offer in place before `decline`.
    @Published var available: Release? {
        didSet {
            if available != oldValue { discardTransfer() }
        }
    }

    @Published private(set) var automaticChecks: Bool
    @Published private(set) var automaticDownloads = false
    @Published private(set) var downloadSettingUnavailable = false
    @Published private(set) var progress: Progress?
    @Published private(set) var link: UpdateLink = .unknown
    @Published private var prepared: UpdateDownload.Package?
    var downloaded: Bool { prepared != nil }
    var waitingForNetwork: Bool { wantsDownload && link != .unrestricted }

    private let guardOfDownloads: SettingGuard?
    private let paths: @Sendable () -> AsyncStream<UpdateLink>
    private var monitoring: Task<Void, Never>?
    private var settings = LatestRequest()
    private var transfer: Task<Void, Never>?
    private var automaticTransfer = false
    private static let checkKey = "automaticUpdateChecks"
    private static let downloadKey = "automaticUpdateDownload"
    private static let declinedKey = "declinedUpdateDigest"
    /// What the channel's newest release is, when the running build is a
    /// prerelease ahead of it. Nil in every other state, including while an
    /// update is on offer.
    @Published private(set) var aheadOfChannel: String?
    @Published private(set) var checking = false
    @Published private(set) var installState: InstallState = .idle
    /// The version the last self-update was reaching for when it did not finish,
    /// read from the handoff note at launch (`UpdateHandoff.reportAtLaunch`).
    /// Kept apart from `note`: every check clears that, and this is true of the
    /// whole launch. Nil when the last update, or none, finished.
    @Published var unfinishedUpdate: String?
    /// A short status for the settings row after a manual check (nil = idle).
    @Published private(set) var note: Note?

    /// What asks GitHub: one request, one answer. The app's is `URLSession`; a test
    /// passes a feed it can hold and release.
    typealias Download = @Sendable (URLRequest) async throws -> (URL, URLResponse)
    typealias Feed = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    /// The app's one instance is `shared`; a test passes its own notice port, store,
    /// feed and the backing the channel is kept in.
    init(notices: AutomationNoticePort = SystemAutomationNotice(area: UpdateService.logArea),
         store: NamespacedStore = AppSettings.store,
         feed: @escaping Feed = { try await URLSession.shared.data(for: $0) },
         channelBacking: KeyValueStore = UserDefaults.standard,
         installed: Installed? = nil,
         confirmStable: @escaping @Sendable () -> Bool = AppBuild.confirmedStable,
         handOver: @escaping Installer.Handover = Installer.replaceAndRelaunch,
         download: Download? = nil,
         guardOfDownloads: SettingGuard? = nil,
         paths: @escaping @Sendable () -> AsyncStream<UpdateLink> = UpdateLink.changes,
         readPage: @escaping @Sendable (Data) throws -> [UpdateManifest] = UpdateService.readPublishedPage) {
        automaticChecks = store.bool(Self.checkKey, default: true)
        self.guardOfDownloads = guardOfDownloads
        self.paths = paths
        self.installed = installed ?? Installed()
        self.confirmStable = confirmStable
        self.handOver = handOver
        self.readPage = readPage
        self.download = download
        self.notices = notices
        self.store = store
        self.feed = feed
        self.channelBacking = channelBacking
    }

    private let download: Download?
    private let feed: Feed
    /// Where the channel is kept: the bare `updateChannel` key, app-wide.
    private let channelBacking: KeyValueStore

    /// Where the two stamps this service keeps are written — when it last
    /// looked, and what it last said out loud.
    ///
    /// **Injected, because a test that drives the announcement writes one of
    /// them**, and `UserDefaults.standard` is shared by every test. Pass
    /// `AppSettings.store.over(InMemoryKeyValueStore())` from a test: the
    /// namespace stays the app's, the backing does not.
    private let store: NamespacedStore

    /// The area every line in this file is filed under, and the name the notice
    /// port carries into the log when macOS says banners are not allowed.
    static let logArea = "update"

    private let notices: AutomationNoticePort

    /// One task, replaced rather than accumulated: the permission prompt can
    /// stand for minutes, and what arrives behind it is the next day's check,
    /// which macOS answers with the same standing decision.
    private var noticeTask: Task<Void, Never>?

    /// The tag last said out loud, so the daily check does not say it again.
    /// The tag as published, never a parsed version: see `UpdateNews.version`.
    static let lastAnnouncedKey = "lastAnnouncedUpdate"

    /// The release cannot be installed from inside Helm, or this build cannot
    /// be replaced by a published bundle, and the browser has been sent to the
    /// page instead.
    ///
    /// **The offer goes with it.** The card asks about `available` before it
    /// asks about the note, so a release left in place would keep «Update &
    /// Relaunch» on screen while a browser opened by itself.
    func decline(_ note: Note) {
        installState = .idle
        self.note = note
        available = nil
    }

    struct Installed {
        var version = AppBuild.shortVersion ?? ""
        var build = AppBuild.buildNumber.flatMap(Int.init)
        var phase = AppBuild.phase
        var takesPublishedBuilds = AppBuild.takesPublishedBuilds
        var location = Bundle.main.bundleURL
        var candidate = AppBuild.packagedChannel == "RC"

        func matchesDisk() -> Bool {
            guard let info = PropertyListFile.infoPlist(ofBundleAt: location),
                  let build, let version = info["CFBundleShortVersionString"] as? String else { return false }
            return info["CFBundleIdentifier"] as? String == AppBuild.releaseIdentifier
                && version == self.version && info["CFBundleVersion"] as? String == String(build)
                && info["HelmChannel"] as? String == (candidate ? "RC" : phase.rawValue.uppercased())
        }
    }

    private let installed: Installed
    private let handOver: Installer.Handover
    private let confirmStable: @Sendable () -> Bool
    @Published private var stableConfirmed = false
    private var pendingStatus: Task<Void, Never>?
    private var lastStatusRead: Date?

    /// RC is an installed status only. It has no selectable feed.
    var installedPhase: UpdateCheck.Channel? {
        guard installed.candidate else { return installed.phase }
        return stableConfirmed ? .stable : nil
    }

    var installedBadge: String? {
        switch installedPhase {
        case nil: return "RC"
        case .stable: return nil
        case .beta: return AppStr.betaBadge
        case .dev: return AppStr.devBadge
        }
    }

    private func refreshStatus() async {
        guard installed.candidate else { return }
        if let pendingStatus { return await pendingStatus.value }
        let task = Task {
            let confirmed = await offTheCooperativePool(confirmStable)
            lastStatusRead = Date()
            stableConfirmed = confirmed
            pendingStatus = nil
        }
        pendingStatus = task
        await task.value
    }

    private func allows(_ manifest: UpdateManifest, on channel: UpdateCheck.Channel) -> Bool {
        // RC ranks above Beta without becoming another subscription.
        if installedPhase == nil, manifest.version == installed.version, manifest.phase != .stable { return false }
        return manifest.eligible(over: installed.version, build: installed.build, phase: installedPhase ?? .beta, feed: channel)
    }

    private let readPage: @Sendable (Data) throws -> [UpdateManifest]
    private var checks = LatestRequest()
    private var subscriptions = LatestRequest()
    private var rejected = Set<String>()
    private let repo = UpdateManifest.repositoryName

    nonisolated private static func readPublishedPage(_ data: Data) throws -> [UpdateManifest] {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "HelmUpdatePublicKey") as? String,
              let key = Data(base64Encoded: raw), key.count == 32 else {
            throw URLError(.userAuthenticationRequired)
        }
        return try UpdateCheck.manifests(data, publicKey: key)
    }

    func later() {
        cancelDownload()
        _ = checks.take()
        available = nil
        note = nil
        installState = .idle
    }

    private func stillSelected(_ release: Release, _ choice: UpdateCheck.Channel) -> Bool {
        guard available == release, choice == channel, let manifest = release.manifest else { return false }
        return allows(manifest, on: choice)
    }

    static let lastCheckKey = "lastUpdateCheck"

    var lastCheck: Int { store.int(Self.lastCheckKey, default: 0) }
    private var scheduled = false
    private var retryAfter: Date?
    private var backoff: TimeInterval = 3600

    func checkOnLaunch(now: Date = Date()) {
        // A Stable subscription checks its feed daily. An installed RC still
        // needs to pick up a host confirmation within six hours, even offline.
        defer {
            if installed.candidate && !scheduled && !checking && pendingStatus == nil {
                let elapsed = now.timeIntervalSince(lastStatusRead ?? .distantPast)
                // Refresh on the last hourly tick before the deadline.
                if elapsed < 0 || elapsed + Self.recheckEvery >= 6 * 3600 {
                    Task { await refreshStatus() }
                }
            }
        }
        guard automaticChecks, !scheduled, !checking, transfer == nil,
              UpdateSchedule(channel: channel).due(lastCheck: lastCheck, now: now) else { return }
        if let retryAfter, retryAfter > now, retryAfter.timeIntervalSince(now) <= 24 * 3600 { return }
        scheduled = true
        Task {
            defer { scheduled = false }
            guard automaticChecks, !checking, transfer == nil else { return }
            await performCheck(manual: false)
        }
    }

    func checkNow() { Task { await performCheck(manual: true) } }

    /// The newest manual check, so only it clears `checking`: an older one that
    /// finishes late must not stop the spinner of the one still waiting.
    private var manualChecks = LatestRequest()

    /// Re-evaluate the subscribed channel's deadline after launch and sleep.
    static let recheckEvery: TimeInterval = 3600

    func startChecking() {
        guard recheck == nil else { return }
        if store.object(Self.downloadKey) != nil {
            let token = settings.take()
            Task { await configureDownloads(restore: true, token: token) }
        }
        checkOnLaunch()
        let tick = RepeatingTick(interval: Self.recheckEvery) { [weak self] in
            self?.checkOnLaunch()
        }
        tick.set(active: true)
        recheck = tick
    }

    /// Whether the hourly tick is armed. Read by a test; the app never asks.
    var isWatchingForUpdates: Bool { recheck?.isRunning == true }

    /// A test leaves nothing behind, and a `Timer` the run loop holds outlives
    /// whoever forgot it. The app never calls this — it stops when the app does.
    func stopChecking() {
        recheck?.set(active: false)
        recheck = nil
        _ = settings.take()
        monitoring?.cancel()
        monitoring = nil
        updateLink(.unknown)
    }

    private var recheck: RepeatingTick?

    deinit { monitoring?.cancel() }

    func setAutomaticChecks(_ enabled: Bool) {
        automaticChecks = enabled
        store.set(enabled, for: Self.checkKey)
        if enabled {
            checkOnLaunch()
            prepareIfAllowed()
        } else {
            if scheduled && !checking { _ = checks.take() }
            if automaticTransfer || downloaded { discardTransfer() }
        }
    }

    /// The existing seal key is fetched off the UI thread, and only for a
    /// requested opt-in. A missing seal is never a legacy preference.
    private var consentBytes: Data { Data("\(Self.downloadKey).\(channel.rawValue)".utf8) }

    private var sealed: Bool {
        guard let guardOfDownloads, guardOfDownloads.isWarm, let mac = store.object(Self.downloadKey) as? String else { return false }
        return guardOfDownloads.verdict(payload: consentBytes, mac: mac) == .sealed
    }

    func setAutomaticDownloads(_ enabled: Bool) {
        let token = settings.take()
        downloadSettingUnavailable = false
        if enabled {
            Task { await configureDownloads(restore: false, token: token) }
        } else {
            store.set(nil, for: Self.downloadKey)
            automaticDownloads = false
            monitoring?.cancel()
            monitoring = nil
            link = .unknown
            if automaticTransfer || downloaded { discardTransfer() }
        }
    }

    private func configureDownloads(restore: Bool, token: Int) async {
        guard let guardOfDownloads else { return }
        await guardOfDownloads.warmKey()
        guard settings.isLatest(token) else { return }
        if !restore {
            let mac = guardOfDownloads.isWarm ? guardOfDownloads.seal(consentBytes) : nil
            store.set(mac, for: Self.downloadKey)
            store.set(nil, for: Self.declinedKey)
        }
        automaticDownloads = sealed
        downloadSettingUnavailable = !automaticDownloads
        guard automaticDownloads else { return }
        if monitoring == nil {
            monitoring = Task { [weak self, paths] in
                for await path in paths() {
                    guard !Task.isCancelled else { return }
                    self?.updateLink(path)
                }
                if !Task.isCancelled { self?.updateLink(.unknown) }
            }
        }
        prepareIfAllowed()
    }

    private var wantsDownload: Bool {
        guard automaticChecks, automaticDownloads, installed.takesPublishedBuilds,
              installState == .idle, !downloaded, let manifest = available?.manifest,
              manifest.schema == 2, manifest.sha256 != store.object(Self.declinedKey) as? String
        else { return false }
        return sealed
    }

    private func updateLink(_ reading: UpdateLink) {
        link = reading
        if reading != .unrestricted && automaticTransfer { discardTransfer() }
        prepareIfAllowed()
    }

    private func prepareIfAllowed() {
        guard wantsDownload, link == .unrestricted, let offer = available,
              let zip = offer.zipURL, let manifest = offer.manifest,
              manifest.download == zip.absoluteString,
              claimAttempt(for: manifest.sha256, now: Int(Date().timeIntervalSince1970)) else { return }
        begin(offer, zip: zip, automatic: true)
    }

    /// Keep a flapping path from repeatedly fetching a large archive. A new
    /// check or launch does not restore the budget. Manual actions bypass it.
    private func claimAttempt(for digest: String, now: Int) -> Bool {
        let key = "updateDownloadAttempts"
        let saved = store.stringArray(key)
        var start = now
        var used = 0
        if saved.count == 3, saved[0] == digest, let stamp = Int(saved[1]), stamp > 0,
           stamp <= now, Double(now - stamp) < UpdateSchedule(channel: channel).interval {
            guard let count = Int(saved[2]), (0 ..< 3).contains(count) else { return false }
            start = stamp
            used = count
        }
        let state = [digest, String(start), String(used + 1)]
        store.set(state, for: key)
        return store.stringArray(key) == state
    }

    func cancelDownload() {
        guard installState != .installing else { return }
        store.set(available?.manifest?.sha256, for: Self.declinedKey)
        discardTransfer()
    }

    private func discardTransfer() {
        _ = subscriptions.take()
        transfer?.cancel()
        transfer = nil
        automaticTransfer = false
        progress = nil
        prepared = nil
        if installState == .downloading || installState == .installing { installState = .idle }
    }

    private func reject(_ manifest: UpdateManifest, failure: InstallState = .failed) async {
        // Continue discovery in this task. Invalidating the offer must not
        // cancel the request that finds a valid fallback.
        transfer = nil
        rejected.insert(manifest.sha256)
        available = nil
        installState = failure
        await performCheck(manual: true)
    }

    /// The button authorizes the displayed offer only.
    /// On success the app terminates (the swap script relaunches it), so this never
    /// returns normally in the happy path.
    func downloadAndInstall(_ rel: Release) {
        // Retry after a failure must work: only an in-flight download/install blocks.
        guard rel == available, installState != .downloading, installState != .installing else { return }
        // `Installer.installZip` refuses this swap too, and must go on refusing:
        // it is the guard over the bundle actually downloaded. Asked here, it
        // costs nothing, spares a download and a hash, and gets its own words
        // rather than «install failed».
        guard installed.takesPublishedBuilds else {
            HelmLog.shared.warn("update", "this build is not \(AppBuild.releaseIdentifier) — manual install")
            decline(.cannotReplaceItself)
            NSWorkspace.shared.open(rel.pageURL)
            return
        }
        guard let zip = rel.zipURL else {
            // A release with no installable asset: decline, so the card stops
            // offering to install what the browser was just sent to fetch.
            HelmLog.shared.warn("update", "no installable asset for \(rel.version) — manual install")
            decline(.manualInstall)
            NSWorkspace.shared.open(rel.pageURL)
            return
        }
        begin(rel, zip: zip, automatic: false)
    }

    private func begin(_ rel: Release, zip: URL, automatic: Bool) {
        let choice = channel
        let consent = subscriptions.take()
        func authorized() -> Bool {
            subscriptions.isLatest(consent) && stillSelected(rel, choice)
                && (!automatic || (automaticDownloads && automaticChecks && sealed && link == .unrestricted))
        }
        guard let manifest = rel.manifest, zip.absoluteString == manifest.download, authorized() else { return }
        automaticTransfer = automatic
        installState = .downloading
        let cached = prepared
        prepared = nil
        transfer = Task { [self] in
            defer {
                if subscriptions.isLatest(consent) {
                    automaticTransfer = false
                    progress = nil
                    transfer = nil
                    if installState == .downloading { installState = .idle }
                }
            }
            do {
                guard authorized() else { return }
                try await confirm(manifest)
                guard authorized() else { return }
                let package: UpdateDownload.Package
                if let cached {
                    package = cached
                } else {
                    let policy = UpdateDownload(automatic: automatic)
                    let req = policy.request(for: zip)
                    let response: URLResponse
                    if let download {
                        let result = try await download(req)
                        package = UpdateDownload.Package(result.0)
                        response = result.1
                    } else {
                        (package, response) = try await policy.fetch(req) { progress = $0 }
                    }
                    guard authorized() else { return }
                    let status = (response as? HTTPURLResponse)?.statusCode
                    guard status == 200 else {
                        HelmLog.shared.warn("update", "download answered HTTP \(status.map(String.init) ?? "none") for \(zip.lastPathComponent)")
                        // Other HTTP failures need the same freshness check as
                        // transport errors before exposing Retry or Download.
                        guard status == 404 else { throw URLError(.badServerResponse) }
                        await reject(manifest)
                        return
                    }
                }
                // Keep the temporary file alive across hashing and the last
                // await in the installer, even in an optimized manual build.
                defer { withExtendedLifetime(package) {} }
                let tmp = package.url
                let expected = manifest.sha256
                let digestMatches = await HelmActivity.phase("update.digest") { @Sendable in
                    await offTheCooperativePool { ReleaseDigest.matches(fileAt: tmp, expected: expected) }
                }
                HelmLog.shared.memory("update.digest")
                guard authorized() else { return }
                guard digestMatches else {
                    HelmLog.shared.error("update", "digest mismatch for \(manifest.asset)")
                    await reject(manifest, failure: .digestMismatch)
                    return
                }
                if automatic {
                    guard manifest.current(in: store) else {
                        decline(.checkFailed)
                        return
                    }
                    prepared = package
                    return
                }
                installState = .installing
                try await Installer.installZip(at: tmp, expectedVersion: manifest.tag,
                                               installedID: AppBuild.releaseIdentifier,
                                               installPath: installed.location.path, manifest: manifest) {
                    app, destination, work, tag in
                    try await confirm(manifest)
                    guard authorized(), installed.matchesDisk() else { throw Installer.InstallError.notReplaceable }
                    try handOver(app, destination, work, tag)
                }
            } catch {
                // A recheck can advance the distribution stamp even when it
                // refuses the transfer. Never offer Retry or a manual link
                // for a superseded, withdrawn or expired decision.
                if available == rel, channel == choice, manifest.schema == 2, !manifest.current(in: store) {
                    decline(.checkFailed)
                    return
                }
                guard authorized() else { return }
                if automatic {
                    HelmLog.shared.failure("update", "automatic download failed", error)
                    return
                }
                HelmLog.shared.failure("update", "install failed", error)
                switch error {
                case Installer.InstallError.versionMismatch, Installer.InstallError.identityMismatch,
                     Installer.InstallError.appNotFound, Installer.InstallError.unzipFailed:
                    await reject(manifest)
                default: installState = .failed
                }
            }
        }
    }

    /// Update channel, persisted app-wide (not a module setting).
    var channel: UpdateCheck.Channel {
        get {
            UpdateCheck.Channel.stored(channelBacking.object(forKey: "updateChannel") as? String)
        }
        set { channelBacking.set(newValue.rawValue, forKey: "updateChannel") }
    }

    /// Switching channels re-checks immediately: a dev opt-in should surface a
    /// prerelease at once, and opting back out must drop a prerelease offer.
    func setChannel(_ channel: UpdateCheck.Channel) {
        guard channel != self.channel else { return }
        // An opt-in to a narrower audience must not cover an edited preference.
        setAutomaticDownloads(false)
        self.channel = channel
        retryAfter = nil
        backoff = 3600
        store.set(nil, for: Self.lastCheckKey)
        _ = checks.take()
        _ = subscriptions.take()
        if installState != .downloading && installState != .installing { installState = .idle }
        available = nil
        aheadOfChannel = nil
        checkNow()
    }

    private func performCheck(manual: Bool) async {
        var token = 0
        if manual {
            token = manualChecks.take()
            checking = true
            note = nil
        }
        defer { if manual, manualChecks.isLatest(token) { checking = false } }

        let channel = self.channel
        let requestID = checks.take()
        func current() -> Bool { checks.isLatest(requestID) && channel == self.channel }
        if installed.candidate {
            await refreshStatus()
            guard current() else { return }
        }
        do {
            var candidates: [UpdateManifest] = []
            var newest: UpdateManifest?
            var page = 1
            while true {
                let base = channel.endpoint(repo: repo)
                let (data, http) = try await request(page == 1 ? base : "\(base)&page=\(page)")
                guard current() else { return }
                guard http.statusCode == 200 else { throw URLError(.badServerResponse) }
                let parsed = await offTheCooperativePool { [readPage] in Result { try readPage(data) } }
                guard current() else { return }
                let records = try parsed.get().filter { $0.schema == 1 || $0.current(in: store) }
                for record in records where channel.includes(record.phase) {
                    if newest.map({ record.newer(than: $0) }) ?? true { newest = record }
                }
                candidates += records.filter {
                    allows($0, on: channel) && !rejected.contains($0.sha256)
                }
                // Follow GitHub pagination without sending a request to an arbitrary Link URL.
                guard http.value(forHTTPHeaderField: "Link")?.contains("rel=\"next\"") == true else { break }
                page += 1
            }
            var selected: UpdateManifest?
            for candidate in candidates.sorted(by: { $0.newer(than: $1) }) {
                guard candidate.schema == 1 || candidate.current(in: store) else { continue }
                // target_commitish can be a moving branch. Resolve the actual tag.
                let (data, response) = try await request("https://api.github.com/repos/\(repo)/commits/\(candidate.tag)")
                guard current() else { return }
                if response.statusCode == 404 { continue }
                guard response.statusCode == 200 else { throw URLError(.badServerResponse) }
                struct Commit: Decodable { let sha: String }
                guard (try? JSONDecoder().decode(Commit.self, from: data))?.sha == candidate.commit else { continue }
                // A concurrent install can observe a withdrawal during the tag request.
                guard candidate.schema == 1 || candidate.current(in: store) else { continue }
                selected = candidate
                break
            }
            guard current() else { return }
            retryAfter = nil
            backoff = 3600
            store.set(Int(Date().timeIntervalSince1970), for: Self.lastCheckKey)
            aheadOfChannel = nil
            guard let m = selected, let pageURL = URL(string: m.page), let zip = URL(string: m.download) else {
                available = nil
                if let newest, installedPhase != .stable,
                   newest.build < (installed.build ?? 0), newest.version != installed.version,
                   UpdateVersion.precedes(newest.version, installed.version) {
                    aheadOfChannel = newest.tag
                    note = nil
                } else if manual { note = .upToDate }
                return
            }
            if installState == .failed || installState == .digestMismatch { installState = .idle }
            available = Release(version: m.tag, pageURL: pageURL, zipURL: zip, downloadURL: pageURL,
                                notes: "", manifest: m)
            note = nil
            tellSomebodyAboutIt(m.tag, startedByHand: manual)
            prepareIfAllowed()
        } catch {
            HelmLog.shared.failure("update", "check failed (\(channel.rawValue))", error)
            if current() {
                retryAfter = Date().addingTimeInterval(backoff)
                backoff = min(backoff * 2, 24 * 3600)
                available = nil
                aheadOfChannel = nil
                if manual { note = .checkFailed }
            }
        }
    }

    /// Re-read the exact release and tag after consent and again at handover.
    /// The GitHub response must still carry the same publisher authorization.
    private func confirm(_ manifest: UpdateManifest) async throws {
        guard manifest.schema != 1 else { return } // Injected legacy fixtures only.
        let base = "https://api.github.com/repos/\(repo)"
        let (row, http) = try await request(base + "/releases/tags/" + manifest.tag)
        guard http.statusCode == 200 else { throw URLError(.badServerResponse) }
        let records = try readPage(Data([91]) + row + Data([93]))
        guard records.count == 1, let live = records.first, live.tag == manifest.tag,
              live.current(in: store), live == manifest else { throw URLError(.cannotParseResponse) }
        let (data, response) = try await request(base + "/commits/" + manifest.tag)
        struct Commit: Decodable { let sha: String }
        guard response.statusCode == 200,
              try JSONDecoder().decode(Commit.self, from: data).sha == manifest.commit,
              manifest.current(in: store) else { throw URLError(.badServerResponse) }
    }

    private func request(_ address: String) async throws -> (Data, HTTPURLResponse) {
        guard let url = URL(string: address) else { throw URLError(.badURL) }
        var req = URLRequest(url: url)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Helm", forHTTPHeaderField: "User-Agent")
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        req.timeoutInterval = 15
        let (data, response) = try await feed(req)
        guard let http = response as? HTTPURLResponse else {
            HelmLog.shared.warn("update", "check got no HTTP answer")
            throw URLError(.badServerResponse)
        }
        return (data, http)
    }

    /// Say out loud that there is a new build, for the person who is not in the
    /// About page looking for one.
    ///
    /// Internal rather than private because it is the seam a test drives:
    /// reaching it through `performCheck` would need GitHub.
    ///
    /// **The stamp is written when the banner was actually posted, and only
    /// then.** A refusal from macOS is not an announcement: the person who
    /// grants Helm notifications tomorrow must still be told about the release
    /// that was waiting for them.
    func tellSomebodyAboutIt(_ version: String, startedByHand: Bool) {
        let told = store.object(Self.lastAnnouncedKey) as? String
        guard let saying = UpdateNews.version(toAnnounce: version,
                                              lastAnnounced: told,
                                              startedByHand: startedByHand)
        else { return }
        let words = AppStr.updateFoundNotice(version: saying)
        let port = notices
        noticeTask?.cancel()
        noticeTask = Task {
            switch await NoticeChannel.tell(port, words) {
            case .posted:
                self.store.set(saying, for: Self.lastAnnouncedKey)
                // English, like every log line. A version is not a name, so it
                // is free of `Redact`.
                HelmLog.shared.info(Self.logArea, "told about \(saying)")
            case .notAllowed:
                HelmLog.shared.info(Self.logArea,
                                    "\(saying) was not announced — macOS says banners are not allowed")
            // The app is going away, or the check was replaced by a later one.
            case .cancelled:
                break
            }
        }
    }
}
