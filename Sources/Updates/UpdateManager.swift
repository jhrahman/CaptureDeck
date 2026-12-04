import Combine
import Foundation

/// Where the update logic meets the outside world. Tests replace all of it.
public struct UpdateEnvironment: Sendable {
    /// The newest release, or nil when there is none.
    public var fetchLatest: @Sendable () async throws -> ReleaseInfo?
    public var download: UpdateInstaller.Download
    public var now: @Sendable () -> Date
    public var installURL: URL
    public var processID: Int32
    /// True when nothing would be lost by restarting right now: no recording, no open editor.
    public var canRestartNow: @MainActor @Sendable () -> Bool
    public var terminate: @MainActor @Sendable () -> Void

    public init(fetchLatest: @escaping @Sendable () async throws -> ReleaseInfo?, download: @escaping UpdateInstaller.Download,
                now: @escaping @Sendable () -> Date = { Date() }, installURL: URL, processID: Int32,
                canRestartNow: @escaping @MainActor @Sendable () -> Bool, terminate: @escaping @MainActor @Sendable () -> Void) {
        (self.fetchLatest, self.download, self.now, self.installURL, self.processID) = (fetchLatest, download, now, installURL, processID)
        (self.canRestartNow, self.terminate) = (canRestartNow, terminate)
    }

    /// GitHub's "latest release" of the project, and a plain download to a file.
    public static func github(repository: String, installURL: URL, processID: Int32,
                              canRestartNow: @escaping @MainActor @Sendable () -> Bool, terminate: @escaping @MainActor @Sendable () -> Void) -> UpdateEnvironment {
        UpdateEnvironment(
            fetchLatest: {
                guard let url = URL(string: "https://api.github.com/repos/\(repository)/releases/latest") else { throw UpdateError.badFeed }
                var request = URLRequest(url: url, timeoutInterval: 20)
                request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                request.setValue("CaptureDeck-Updater", forHTTPHeaderField: "User-Agent")      // a plain client name: nothing about the user
                let (data, response) = try await URLSession.shared.data(for: request)
                switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
                case 200: return try ReleaseInfo.parse(data)
                case 404: return nil
                case 403, 429: throw UpdateError.rateLimited
                case let code: throw UpdateError.network("GitHub answered \(code).")
                }
            },
            download: { url, destination in
                var request = URLRequest(url: url, timeoutInterval: 60)
                request.setValue("CaptureDeck-Updater", forHTTPHeaderField: "User-Agent")
                let (temporary, response) = try await URLSession.shared.download(for: request)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError.network("The download was refused.") }
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.moveItem(at: temporary, to: destination)
            },
            installURL: installURL, processID: processID, canRestartNow: canRestartNow, terminate: terminate)
    }
}

/// Keeps the app up to date: asks GitHub for the latest release now and then, downloads and checks a newer one, and puts it in place
/// when the app is next idle or quits. Nothing is replaced while a recording runs or an editor is open.
@MainActor
public final class UpdateManager: ObservableObject {
    public enum State: Equatable {
        case idle
        case checking
        case upToDate(checked: Date)
        case downloading(SemanticVersion)
        /// Downloaded and verified; installed when the app next restarts.
        case ready(SemanticVersion)
        case installing(SemanticVersion)
        case failed(String)
    }

    @Published public private(set) var state = State.idle
    @Published public private(set) var lastChecked: Date?
    /// Said once a check has found a newer release, so it can be shown or read.
    @Published public private(set) var latest: ReleaseInfo?

    public let currentVersion: SemanticVersion
    private let environment: UpdateEnvironment
    private let installer: UpdateInstaller
    private var staged: StagedUpdate?
    private var task: Task<Void, Never>?
    private var schedule: Task<Void, Never>?
    /// Looked up each time, so turning the setting on or off takes effect at once.
    public var isAutomatic: () -> Bool = { false }
    /// Checks at least this far apart, however often the app starts.
    public static let minimumGap: TimeInterval = 3600
    /// While the app stays open, a check every this often.
    public static let interval: TimeInterval = 6 * 3600
    /// Remembering the last check between launches.
    public var persistLastChecked: (Date) -> Void = { _ in }

    public init(currentVersion: SemanticVersion, environment: UpdateEnvironment, workFolder: URL, bundleIdentifier: String, allowFiles: Bool = false, lastChecked: Date? = nil) {
        self.currentVersion = currentVersion
        self.environment = environment
        self.installer = UpdateInstaller(workFolder: workFolder, bundleIdentifier: bundleIdentifier, currentVersion: currentVersion, allowFiles: allowFiles)
        self.lastChecked = lastChecked
    }

    /// A check is due when none has run lately.
    public func isCheckDue(now: Date? = nil) -> Bool {
        guard let last = lastChecked else { return true }
        return (now ?? environment.now()).timeIntervalSince(last) >= Self.minimumGap
    }

    // MARK: Schedule

    /// Starts checking in the background (after a short wait so launching stays quick), and then every few hours. Cheap while idle: it
    /// sleeps in between.
    public func startSchedule(firstDelay: TimeInterval = 30) {
        schedule?.cancel()
        schedule = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(firstDelay * 1_000_000_000))
            while !Task.isCancelled {
                guard let self else { return }
                if self.isAutomatic(), self.isCheckDue() { await self.check(userInitiated: false) }
                try? await Task.sleep(nanoseconds: UInt64(Self.interval * 1_000_000_000))
            }
        }
    }

    public func stopSchedule() { schedule?.cancel(); schedule = nil }

    // MARK: Checking and downloading

    /// Asks GitHub for the latest release. `userInitiated` checks always run and say so when nothing is new; the automatic ones also
    /// download and prepare what they find.
    public func check(userInitiated: Bool) async {
        switch state { case .checking, .downloading, .installing: return; default: break }
        state = .checking
        do {
            let release = try await environment.fetchLatest()
            let now = environment.now()
            lastChecked = now
            persistLastChecked(now)
            guard let release, release.version > currentVersion else {
                latest = nil
                state = .upToDate(checked: now)
                return
            }
            latest = release
            if isAutomatic() || userInitiated { await prepare(release) } else { state = .upToDate(checked: now) }
        } catch let error as UpdateError {
            state = .failed(error == .noRelease ? "No release was found." : error.message)
        } catch {
            state = .failed(UpdateError.network(error.localizedDescription).message)
        }
    }

    /// Downloads and checks `release`; once it is ready, installs it now if nothing would be interrupted.
    private func prepare(_ release: ReleaseInfo) async {
        state = .downloading(release.version)
        do {
            staged = try await installer.stage(release, download: environment.download)
            state = .ready(release.version)
            if environment.canRestartNow() { try restartToUpdate() }
        } catch let error as UpdateError {
            state = .failed(error.message)
        } catch {
            state = .failed(UpdateError.installFailed(error.localizedDescription).message)
        }
    }

    // MARK: Installing

    public var hasReadyUpdate: Bool { staged != nil }

    /// Installs the prepared update and restarts the app.
    public func restartToUpdate() throws {
        guard let staged else { return }
        state = .installing(staged.version)
        do {
            try installer.install(staged, replacing: environment.installURL, waitingFor: environment.processID, relaunch: true)
            self.staged = nil
            environment.terminate()
        } catch let error as UpdateError {
            state = .failed(error.message)
            throw error
        }
    }

    /// Called as the app quits: a prepared update is put in place after it has gone, without relaunching.
    public func installOnQuit() {
        guard let staged else { return }
        _ = try? installer.install(staged, replacing: environment.installURL, waitingFor: environment.processID, relaunch: false)
        self.staged = nil
    }

    // MARK: Words for the Settings row

    public var statusText: String {
        switch state {
        case .idle:
            return "Version \(currentVersion)" + (lastChecked.map { " · checked \(Self.relative($0, now: environment.now()))" } ?? "")
        case .checking: return "Checking for updates…"
        case .upToDate(let date): return "Version \(currentVersion) · up to date (checked \(Self.relative(date, now: environment.now())))"
        case .downloading(let version): return "Downloading \(version)…"
        case .ready(let version): return "\(version) is ready. It installs when CaptureDeck restarts."
        case .installing(let version): return "Installing \(version)…"
        case .failed(let message): return message
        }
    }

    static func relative(_ date: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 60 { return "just now" }
        if seconds < 3600 { return "\(Int(seconds / 60)) min ago" }
        if seconds < 86400 { return "\(Int(seconds / 3600)) h ago" }
        return "\(Int(seconds / 86400)) d ago"
    }
}
