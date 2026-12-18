import Foundation
import Testing
@testable import Updates

// MARK: - Helpers

private enum Sandbox {
    static func folder() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("updates-tests-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @discardableResult
    static func run(_ path: String, _ args: [String]) -> Int32 { Run.program(path, args).status }

    /// A tiny but real app bundle, ad hoc signed like a release build.
    static func makeApp(in folder: URL, version: String, bundleID: String = "app.capturedeck.CaptureDeck", sign: Bool = true) -> URL {
        let app = folder.appendingPathComponent("CaptureDeck.app")
        try? FileManager.default.removeItem(at: app)
        try! FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        let exe = app.appendingPathComponent("Contents/MacOS/CaptureDeck")
        try! "#!/bin/bash\necho \(version)\n".write(to: exe, atomically: true, encoding: .utf8)
        try! FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)
        let plist: [String: Any] = ["CFBundleIdentifier": bundleID, "CFBundleExecutable": "CaptureDeck", "CFBundleShortVersionString": version,
                                    "CFBundleVersion": "1", "CFBundlePackageType": "APPL"]
        try! (plist as NSDictionary).write(to: app.appendingPathComponent("Contents/Info.plist"))
        if sign { run("/usr/bin/codesign", ["--force", "--sign", "-", app.path]) }
        return app
    }

    /// A "release" in a folder: the zip and its checksum list, reachable by file:// URL.
    static func makeRelease(in folder: URL, tag: String, app: URL, tamper: Bool = false, withChecksums: Bool = true) -> ReleaseInfo {
        let zip = folder.appendingPathComponent("CaptureDeck.zip")
        try? FileManager.default.removeItem(at: zip)
        run("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", "--keepParent", app.path, zip.path])
        let sums = folder.appendingPathComponent("SHA256SUMS.txt")
        let hash = try! Checksums.sha256(of: zip)
        try! "\(hash)  CaptureDeck.zip\n".write(to: sums, atomically: true, encoding: .utf8)
        if tamper { var data = try! Data(contentsOf: zip); data.append(contentsOf: [0, 1, 2]); try! data.write(to: zip) }
        var assets = [ReleaseInfo.Asset(name: "CaptureDeck.zip", url: zip)]
        if withChecksums { assets.append(ReleaseInfo.Asset(name: "SHA256SUMS.txt", url: sums)) }
        return ReleaseInfo(tag: tag, version: SemanticVersion(tag)!, pageURL: nil, assets: assets)
    }

    static let copy: UpdateInstaller.Download = { url, destination in
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.copyItem(at: url, to: destination)
    }

    static func version(of app: URL) -> String? {
        let data = try? Data(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        return (data.flatMap { try? PropertySerialization.dictionary($0) })?["CFBundleShortVersionString"] as? String
    }
}

// MARK: - Versions, feed and checksums

struct VersionAndFeedTests {
    @Test func versionsCompareByTheirNumbers() {
        let v = { (s: String) in SemanticVersion(s)! }
        #expect(v("0.4.0") > v("0.3.0") && v("1.0.0") > v("0.99.9") && v("0.10.0") > v("0.9.0"))
        #expect(v("v0.3.0") == v("0.3.0") && v("1.0") == v("1.0.0"))
        #expect(v("0.4.0-beta") < v("0.4.0") && v("0.4.0-beta") > v("0.3.9"))
        #expect(!(v("0.3.0") > v("0.3.0")))
        #expect(SemanticVersion("") == nil && SemanticVersion("latest") == nil && SemanticVersion("1.x") == nil && SemanticVersion("-1") == nil)
        #expect(v("1.2.3").description == "1.2.3" && v("v2.0.0-rc1").description == "2.0.0-rc1")
    }

    private let repository = "jhrahman/CaptureDeck"
    private let mac = OperatingSystemVersion(majorVersion: 14, minorVersion: 2, patchVersion: 0)

    private func feed(_ text: String) throws -> ReleaseInfo? { try ReleaseInfo.parseFeed(Data(text.utf8), repository: repository, system: mac) }

    @Test func theFeedNamesAVersionAndTheAddressesAreWorkedOutFromIt() throws {
        let release = try #require(try feed(#"{"version":"0.5.1","minimumSystemVersion":"13.0"}"#))
        #expect(release.version == SemanticVersion("0.5.1")! && release.tag == "v0.5.1")
        #expect(release.archive?.url.absoluteString == "https://github.com/jhrahman/CaptureDeck/releases/download/v0.5.1/CaptureDeck.zip")
        #expect(release.checksums?.url.absoluteString == "https://github.com/jhrahman/CaptureDeck/releases/download/v0.5.1/SHA256SUMS.txt")
        #expect(release.assets.allSatisfy { ReleaseInfo.isTrusted($0.url) })
        #expect(ReleaseInfo.feedURL(repository: repository)?.absoluteString == "https://github.com/jhrahman/CaptureDeck/releases/latest/download/update.json")
        #expect(ReleaseInfo.feedURL(repository: repository)?.host != "api.github.com", "the API has an hourly limit")
    }

    @Test func aFeedCanNeverSupplyAnAddressOfItsOwn() throws {
        let release = try #require(try feed(#"{"version":"9.0.0","url":"https://evil.example.com/x.zip"}"#))
        #expect(release.assets.allSatisfy { $0.url.host == "github.com" })
        for bad in [#"{"version":"1.0.0-beta"}"#, #"{"version":"../../evil"}"#, #"{"version":"1.0.0/../x"}"#, #"{"version":"nightly"}"#, #"{}"#, "<html>"] {
            #expect(throws: UpdateError.badFeed, "\(bad)") { try feed(bad) }
        }
    }

    @Test func aReleaseForANewerMacOSIsNotOffered() throws {
        #expect(try feed(#"{"version":"2.0.0","minimumSystemVersion":"15.0"}"#) == nil)
        #expect(try feed(#"{"version":"2.0.0","minimumSystemVersion":"14.2"}"#) != nil)
        #expect(try feed(#"{"version":"2.0.0"}"#) != nil)
    }

    @Test func eachAnswerFromGitHubMeansTheRightThing() throws {
        let good = Data(#"{"version":"0.6.0"}"#.utf8), here = URL(string: "https://objects.githubusercontent.com/x/update.json")
        func read(_ status: Int, _ data: Data = good, _ url: URL? = here) throws -> ReleaseInfo? { try ReleaseInfo.read(status: status, data: data, from: url, repository: repository) }
        #expect(try read(200)?.version == SemanticVersion("0.6.0")!)
        #expect(throws: UpdateError.missingFeed) { try read(404) }
        #expect(throws: UpdateError.rateLimited) { try read(429) }
        #expect(throws: UpdateError.rateLimited) { try read(403) }
        #expect(throws: UpdateError.network("GitHub answered 500.")) { try read(500) }
        #expect(throws: UpdateError.untrustedSource) { try read(200, good, URL(string: "https://evil.example.com/update.json")) }
        #expect(throws: UpdateError.badFeed) { try read(200, Data(repeating: 32, count: 100_000)) }
    }

    /// The file the release script writes must be one the app can read.
    @Test func theReleaseScriptsFeedIsReadByTheApp() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("feed-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: out) }
        #expect(Run.program("/bin/bash", [root.appendingPathComponent("scripts/make-update-feed.sh").path, out.path]).status == 0)
        let plist = try PropertySerialization.dictionary(Data(contentsOf: root.appendingPathComponent("Packaging/Info.plist")))
        let release = try #require(try ReleaseInfo.parseFeed(Data(contentsOf: out), repository: repository))
        #expect(release.version.description == plist["CFBundleShortVersionString"] as? String)
    }

    @Test func onlyGitHubOverHTTPSMaySupplyAnUpdate() {
        for ok in ["https://github.com/a/b/releases/download/v1/x.zip", "https://objects.githubusercontent.com/x", "https://api.github.com/x"] {
            #expect(ReleaseInfo.isTrusted(URL(string: ok)!), "\(ok)")
        }
        for bad in ["http://github.com/x.zip", "https://evil.example.com/x.zip", "https://github.com.evil.com/x.zip", "https://notgithub.com/x", "ftp://github.com/x"] {
            #expect(!ReleaseInfo.isTrusted(URL(string: bad)!), "\(bad)")
        }
        #expect(!ReleaseInfo.isTrusted(URL(fileURLWithPath: "/tmp/x.zip")) && ReleaseInfo.isTrusted(URL(fileURLWithPath: "/tmp/x.zip"), allowFiles: true))
    }

    @Test func checksumsAreFoundByFileName() {
        let list = "AAAA1111  CaptureDeck.dmg\nBBBB2222  CaptureDeck.zip\nCCCC3333 *Other.zip\n"
        #expect(Checksums.expected(for: "CaptureDeck.zip", in: list) == "bbbb2222")
        #expect(Checksums.expected(for: "Other.zip", in: list) == "cccc3333")
        #expect(Checksums.expected(for: "Missing.zip", in: list) == nil)
    }

    @Test func aFilesChecksumIsTheStandardSHA256() throws {
        let file = Sandbox.folder().appendingPathComponent("hello.txt")
        try "hello\n".write(to: file, atomically: true, encoding: .utf8)
        #expect(try Checksums.sha256(of: file) == "5891b5b522d5df086d0ff0b110fbd9d21bb4fc7163af34d08286a2e846f6be03")
    }
}

// MARK: - Staging a download

struct StagingTests {
    private func installer(_ work: URL, current: String = "0.3.0") -> UpdateInstaller {
        UpdateInstaller(workFolder: work, bundleIdentifier: "app.capturedeck.CaptureDeck", currentVersion: SemanticVersion(current)!, allowFiles: true)
    }

    @Test func aGenuineNewerReleaseIsDownloadedCheckedAndStaged() async throws {
        let dir = Sandbox.folder(), work = Sandbox.folder()
        let release = Sandbox.makeRelease(in: dir, tag: "v0.4.0", app: Sandbox.makeApp(in: dir, version: "0.4.0"))
        let staged = try await installer(work).stage(release, download: Sandbox.copy)
        #expect(staged.version == SemanticVersion("0.4.0")! && Sandbox.version(of: staged.appURL) == "0.4.0")
    }

    @Test func aTamperedDownloadIsRefused() async {
        let dir = Sandbox.folder(), work = Sandbox.folder()
        let release = Sandbox.makeRelease(in: dir, tag: "v0.4.0", app: Sandbox.makeApp(in: dir, version: "0.4.0"), tamper: true)
        await #expect(throws: UpdateError.checksumMismatch) { try await installer(work).stage(release, download: Sandbox.copy) }
    }

    @Test func aReleaseWithoutAChecksumListIsRefusedNotTrusted() async {
        let dir = Sandbox.folder(), work = Sandbox.folder()
        let release = Sandbox.makeRelease(in: dir, tag: "v0.4.0", app: Sandbox.makeApp(in: dir, version: "0.4.0"), withChecksums: false)
        await #expect(throws: UpdateError.checksumMissing) { try await installer(work).stage(release, download: Sandbox.copy) }
    }

    @Test func anAppWithAnotherIdentityIsRefused() async {
        let dir = Sandbox.folder(), work = Sandbox.folder()
        let release = Sandbox.makeRelease(in: dir, tag: "v0.4.0", app: Sandbox.makeApp(in: dir, version: "0.4.0", bundleID: "com.other.App"))
        await #expect(throws: UpdateError.self) { try await installer(work).stage(release, download: Sandbox.copy) }
    }

    @Test func anAppWhoseVersionDiffersFromTheAnnouncementIsRefused() async {
        let dir = Sandbox.folder(), work = Sandbox.folder()
        let release = Sandbox.makeRelease(in: dir, tag: "v0.5.0", app: Sandbox.makeApp(in: dir, version: "0.4.0"))
        await #expect(throws: UpdateError.self) { try await installer(work).stage(release, download: Sandbox.copy) }
    }

    @Test func aBrokenSignatureIsRefused() async {
        let dir = Sandbox.folder(), work = Sandbox.folder()
        let app = Sandbox.makeApp(in: dir, version: "0.4.0")
        try! "tampered".write(to: app.appendingPathComponent("Contents/MacOS/extra.txt"), atomically: true, encoding: .utf8)   // after signing
        let release = Sandbox.makeRelease(in: dir, tag: "v0.4.0", app: app)
        await #expect(throws: UpdateError.signatureInvalid) { try await installer(work).stage(release, download: Sandbox.copy) }
    }

    @Test func aReleaseThatIsNotNewerIsNeverDownloaded() async {
        let dir = Sandbox.folder(), work = Sandbox.folder()
        let release = Sandbox.makeRelease(in: dir, tag: "v0.3.0", app: Sandbox.makeApp(in: dir, version: "0.3.0"))
        await #expect(throws: UpdateError.notNewer) { try await installer(work).stage(release, download: { _, _ in Issue.record("it should not download") }) }
    }

    @Test func anUntrustedSourceIsRefusedBeforeAnythingIsFetched() async throws {
        let release = ReleaseInfo(tag: "v0.4.0", version: SemanticVersion("0.4.0")!, pageURL: nil,
                                  assets: ["CaptureDeck.zip", "SHA256SUMS.txt"].map { ReleaseInfo.Asset(name: $0, url: URL(string: "https://evil.example.com/\($0)")!) })
        let strict = UpdateInstaller(workFolder: Sandbox.folder(), bundleIdentifier: "app.capturedeck.CaptureDeck", currentVersion: SemanticVersion("0.3.0")!)
        await #expect(throws: UpdateError.untrustedSource) { try await strict.stage(release, download: { _, _ in Issue.record("it should not download") }) }
    }
}

// MARK: - Swapping the app

struct InstallTests {
    private func installer(_ work: URL) -> UpdateInstaller {
        UpdateInstaller(workFolder: work, bundleIdentifier: "app.capturedeck.CaptureDeck", currentVersion: SemanticVersion("0.3.0")!, allowFiles: true)
    }

    @Test func theNewAppReplacesTheOldOneAndNothingIsLeftBehind() async throws {
        let dir = Sandbox.folder(), work = Sandbox.folder(), apps = Sandbox.folder()
        let installed = Sandbox.makeApp(in: apps, version: "0.3.0")
        let release = Sandbox.makeRelease(in: dir, tag: "v0.4.0", app: Sandbox.makeApp(in: dir, version: "0.4.0"))
        let inst = installer(work)
        let staged = try await inst.stage(release, download: Sandbox.copy)
        try inst.install(staged, replacing: installed, waitingFor: 999_999, relaunch: false, wait: true)
        #expect(Sandbox.version(of: installed) == "0.4.0")
        #expect(try FileManager.default.contentsOfDirectory(atPath: apps.path) == ["CaptureDeck.app"], "no backup is left")
        #expect(Run.program("/usr/bin/codesign", ["--verify", "--deep", "--strict", installed.path]).status == 0)
    }

    @Test func ifTheCopyFailsTheOldAppIsPutBack() async throws {
        let dir = Sandbox.folder(), work = Sandbox.folder(), apps = Sandbox.folder()
        let installed = Sandbox.makeApp(in: apps, version: "0.3.0")
        let release = Sandbox.makeRelease(in: dir, tag: "v0.4.0", app: Sandbox.makeApp(in: dir, version: "0.4.0"))
        let inst = installer(work)
        let staged = try await inst.stage(release, download: Sandbox.copy)
        try FileManager.default.removeItem(at: staged.appURL)                    // the new copy vanishes before the swap
        #expect(throws: UpdateError.self) { try inst.install(staged, replacing: installed, waitingFor: 999_999, relaunch: false, wait: true) }
        #expect(Sandbox.version(of: installed) == "0.3.0", "the old version is back")
        #expect(try FileManager.default.contentsOfDirectory(atPath: apps.path) == ["CaptureDeck.app"])
    }

    @Test func itWaitsForTheRunningAppToQuitBeforeTouchingIt() async throws {
        let dir = Sandbox.folder(), work = Sandbox.folder(), apps = Sandbox.folder()
        let installed = Sandbox.makeApp(in: apps, version: "0.3.0")
        let release = Sandbox.makeRelease(in: dir, tag: "v0.4.0", app: Sandbox.makeApp(in: dir, version: "0.4.0"))
        let inst = installer(work)
        let staged = try await inst.stage(release, download: Sandbox.copy)
        // A real process that stays alive for a moment: the swap must not happen until it has gone.
        let sleeper = Process(); sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep"); sleeper.arguments = ["3"]
        try sleeper.run()
        try inst.install(staged, replacing: installed, waitingFor: sleeper.processIdentifier, relaunch: false)       // detached
        try await Task.sleep(nanoseconds: 1_000_000_000)
        #expect(Sandbox.version(of: installed) == "0.3.0", "still the old app while the process runs")
        // Polled rather than `waitUntilExit`, which can miss the exit when called from a concurrent task and then never returns.
        while sleeper.isRunning { try await Task.sleep(nanoseconds: 100_000_000) }
        let end = Date().addingTimeInterval(15)
        while Sandbox.version(of: installed) != "0.4.0", Date() < end { try await Task.sleep(nanoseconds: 200_000_000) }
        #expect(Sandbox.version(of: installed) == "0.4.0", "replaced once it had quit")
    }

    @Test func aFolderTheAppCannotWriteToIsReportedNotAttempted() throws {
        let staged = StagedUpdate(version: SemanticVersion("0.4.0")!, appURL: URL(fileURLWithPath: "/tmp/none.app"), folder: Sandbox.folder())
        let locked = Sandbox.folder()
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path) }
        #expect(throws: UpdateError.notWritable) {
            try installer(Sandbox.folder()).install(staged, replacing: locked.appendingPathComponent("CaptureDeck.app"), waitingFor: 1, relaunch: false, wait: true)
        }
    }
}

// MARK: - The manager

@MainActor
struct UpdateManagerTests {
    private struct Rig {
        let manager: UpdateManager
        let calls: Calls
        let apps: URL
        let installed: URL
        final class Calls: @unchecked Sendable { var fetches = 0; var downloads = 0; var terminated = 0; var canRestart = false }
    }

    private func rig(current: String = "0.3.0", release: (@Sendable (URL) -> ReleaseInfo?)? = nil, throwing: UpdateError? = nil,
                     automatic: Bool = true, idle: Bool = false, now: Date = Date()) -> Rig {
        let dir = Sandbox.folder(), apps = Sandbox.folder()
        let installed = Sandbox.makeApp(in: apps, version: current)
        let feed = release?(dir)
        let calls = Rig.Calls(); calls.canRestart = idle
        let env = UpdateEnvironment(
            fetchLatest: { calls.fetches += 1; if let throwing { throw throwing }; return feed },
            download: { url, destination in calls.downloads += 1; try await Sandbox.copy(url, destination) },
            now: { now }, installURL: installed, processID: 999_999,
            canRestartNow: { calls.canRestart }, terminate: { calls.terminated += 1 })
        let manager = UpdateManager(currentVersion: SemanticVersion(current)!, environment: env, workFolder: Sandbox.folder(),
                                    bundleIdentifier: "app.capturedeck.CaptureDeck", allowFiles: true)
        manager.isAutomatic = { automatic }
        return Rig(manager: manager, calls: calls, apps: apps, installed: installed)
    }

    private func newRelease(_ version: String = "0.4.0") -> @Sendable (URL) -> ReleaseInfo? {
        { dir in Sandbox.makeRelease(in: dir, tag: "v\(version)", app: Sandbox.makeApp(in: dir, version: version)) }
    }

    @Test func whenTheLatestReleaseIsThisVersionItSaysUpToDateAndDownloadsNothing() async {
        let r = rig(release: { dir in Sandbox.makeRelease(in: dir, tag: "v0.3.0", app: Sandbox.makeApp(in: dir, version: "0.3.0")) })
        await r.manager.check(userInitiated: true)
        guard case .upToDate = r.manager.state else { Issue.record("state is \(r.manager.state)"); return }
        #expect(r.calls.downloads == 0 && r.manager.statusText.contains("up to date") && r.manager.lastChecked != nil)
    }

    @Test func aNewerReleaseIsDownloadedAndKeptReadyWhenTheAppIsBusy() async {
        let r = rig(release: newRelease(), idle: false)
        await r.manager.check(userInitiated: false)
        #expect(r.manager.state == .ready(SemanticVersion("0.4.0")!))
        #expect(r.manager.hasReadyUpdate && r.calls.terminated == 0, "busy: nothing is restarted")
        #expect(Sandbox.version(of: r.installed) == "0.3.0", "and nothing has been replaced yet")
        #expect(r.manager.statusText.contains("installs when"))
    }

    @Test func itInstallsAtOnceAndRestartsWhenNothingWouldBeLost() async throws {
        let r = rig(release: newRelease(), idle: true)
        await r.manager.check(userInitiated: false)
        #expect(r.calls.terminated == 1, "the app quits so the swap can happen")
        let end = Date().addingTimeInterval(15)
        while Sandbox.version(of: r.installed) != "0.4.0", Date() < end { try await Task.sleep(nanoseconds: 200_000_000) }
        #expect(Sandbox.version(of: r.installed) == "0.4.0")
    }

    @Test func aReadyUpdateIsInstalledWhenTheAppQuits() async throws {
        let r = rig(release: newRelease(), idle: false)
        await r.manager.check(userInitiated: false)
        r.manager.installOnQuit()
        let end = Date().addingTimeInterval(15)
        while Sandbox.version(of: r.installed) != "0.4.0", Date() < end { try await Task.sleep(nanoseconds: 200_000_000) }
        #expect(Sandbox.version(of: r.installed) == "0.4.0")
        #expect(!r.manager.hasReadyUpdate)
    }

    @Test func withAutomaticUpdatesOffANewReleaseIsOnlyMentionedNeverDownloadedUnlessAsked() async {
        let r = rig(release: newRelease(), automatic: false)
        await r.manager.check(userInitiated: false)
        #expect(r.calls.downloads == 0 && !r.manager.hasReadyUpdate)
        #expect(r.manager.latest?.version == SemanticVersion("0.4.0")!, "it knows one exists")
        await r.manager.check(userInitiated: true)                                    // the user pressed Check now
        #expect(r.calls.downloads > 0 && r.manager.hasReadyUpdate)
    }

    @Test func aTamperedReleaseEndsInAMessageAndChangesNothing() async {
        let r = rig(release: { dir in Sandbox.makeRelease(in: dir, tag: "v0.4.0", app: Sandbox.makeApp(in: dir, version: "0.4.0"), tamper: true) }, idle: true)
        await r.manager.check(userInitiated: false)
        guard case .failed(let message) = r.manager.state else { Issue.record("state is \(r.manager.state)"); return }
        #expect(message.contains("checksum") && r.calls.terminated == 0 && Sandbox.version(of: r.installed) == "0.3.0")
    }

    @Test func networkAndRateLimitProblemsAreExplainedInPlainWords() async {
        let limited = rig(throwing: .rateLimited)
        await limited.manager.check(userInitiated: true)
        #expect(limited.manager.state == .failed(UpdateError.rateLimited.message))
        let missing = rig(throwing: .missingFeed)
        await missing.manager.check(userInitiated: true)
        #expect(missing.manager.state == .failed(UpdateError.missingFeed.message), "never reported as up to date")
        let unusable = rig(release: { _ in nil })                                    // needs a newer macOS than this one
        await unusable.manager.check(userInitiated: true)
        guard case .upToDate = unusable.manager.state else { Issue.record("a release this Mac cannot run reads as up to date"); return }
    }

    @Test func checksAreNotRepeatedMoreOftenThanOncePerHour() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let r = rig(now: t0)
        #expect(r.manager.isCheckDue(now: t0), "never checked: due")
        let recent = UpdateManager(currentVersion: SemanticVersion("0.3.0")!, environment: UpdateEnvironment(fetchLatest: { nil }, download: { _, _ in }, now: { t0 },
                                   installURL: r.installed, processID: 1, canRestartNow: { false }, terminate: {}), workFolder: Sandbox.folder(),
                                   bundleIdentifier: "x", lastChecked: t0.addingTimeInterval(-600))
        #expect(!recent.isCheckDue(now: t0) && recent.isCheckDue(now: t0.addingTimeInterval(3000)))
    }

    @Test func theScheduleChecksOnlyWhileAutomaticIsOnAndOnlyAfterItsFirstDelay() async throws {
        let on = rig(release: { _ in nil }, automatic: true)
        on.manager.startSchedule(firstDelay: 0.05)
        try await Task.sleep(nanoseconds: 400_000_000)
        on.manager.stopSchedule()
        #expect(on.calls.fetches == 1)
        let off = rig(release: { _ in nil }, automatic: false)
        off.manager.startSchedule(firstDelay: 0.05)
        try await Task.sleep(nanoseconds: 400_000_000)
        off.manager.stopSchedule()
        #expect(off.calls.fetches == 0, "automatic off: nothing is requested")
    }

    @Test func statusWordsReadWell() {
        #expect(UpdateManager.relative(Date(timeIntervalSince1970: 1000), now: Date(timeIntervalSince1970: 1030)) == "just now")
        #expect(UpdateManager.relative(Date(timeIntervalSince1970: 0), now: Date(timeIntervalSince1970: 7200)) == "2 h ago")
        #expect(UpdateManager.relative(Date(timeIntervalSince1970: 0), now: Date(timeIntervalSince1970: 300)) == "5 min ago")
    }
}
