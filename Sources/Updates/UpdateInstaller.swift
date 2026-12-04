import Foundation

/// A downloaded, checked copy of a newer app, waiting to be put in place.
public struct StagedUpdate: Equatable, Sendable {
    public let version: SemanticVersion
    public let appURL: URL
    public let folder: URL
}

/// Runs a program and waits for it, without ever blocking a pool thread on the run loop.
enum Run {
    struct Result { let status: Int32; let output: String }

    static func program(_ path: String, _ arguments: [String]) -> Result {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        do { try process.run() } catch { return Result(status: -1, output: error.localizedDescription) }
        final class Box: @unchecked Sendable { var data = Data() }
        let box = Box()
        let read = DispatchSemaphore(value: 0)
        DispatchQueue.global().async { box.data = pipe.fileHandleForReading.readDataToEndOfFile(); read.signal() }
        exited.wait()
        _ = read.wait(timeout: .now() + 10)
        return Result(status: process.terminationStatus, output: String(decoding: box.data, as: UTF8.self))
    }
}

/// Downloads a release, proves it is what it claims to be, and swaps it in for the running app.
public struct UpdateInstaller: Sendable {
    /// Where an update is kept while it is checked and until it is installed.
    public let workFolder: URL
    public let bundleIdentifier: String
    public let currentVersion: SemanticVersion
    /// Whether file:// sources are accepted (tests only).
    public var allowFiles = false

    public init(workFolder: URL, bundleIdentifier: String, currentVersion: SemanticVersion, allowFiles: Bool = false) {
        self.workFolder = workFolder
        self.bundleIdentifier = bundleIdentifier
        self.currentVersion = currentVersion
        self.allowFiles = allowFiles
    }

    /// Fetches `url` into `destination`. Replaceable, so tests need no network.
    public typealias Download = @Sendable (_ url: URL, _ destination: URL) async throws -> Void

    // MARK: Checking a download

    /// Downloads the release's archive and checksum list, checks the archive against the list, opens it, and makes sure it is a newer,
    /// validly signed copy of this very app. Nothing is installed.
    public func stage(_ release: ReleaseInfo, download: Download) async throws -> StagedUpdate {
        guard release.version > currentVersion else { throw UpdateError.notNewer }
        guard let archive = release.archive else { throw UpdateError.missingAsset(ReleaseInfo.archiveName) }
        guard let sums = release.checksums else { throw UpdateError.checksumMissing }
        for url in [archive.url, sums.url] where !ReleaseInfo.isTrusted(url, allowFiles: allowFiles) { throw UpdateError.untrustedSource }

        let folder = workFolder.appendingPathComponent(release.version.description, isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let zip = folder.appendingPathComponent(ReleaseInfo.archiveName)
        let list = folder.appendingPathComponent(ReleaseInfo.checksumsName)
        do {
            try await download(sums.url, list)
            try await download(archive.url, zip)
        } catch let error as UpdateError { throw error } catch { throw UpdateError.network(error.localizedDescription) }

        guard let text = try? String(contentsOf: list, encoding: .utf8), let expected = Checksums.expected(for: ReleaseInfo.archiveName, in: text) else {
            throw UpdateError.checksumMissing
        }
        guard (try? Checksums.sha256(of: zip)) == expected else { throw UpdateError.checksumMismatch }

        let extracted = folder.appendingPathComponent("extracted", isDirectory: true)
        let unzip = Run.program("/usr/bin/ditto", ["-x", "-k", zip.path, extracted.path])
        guard unzip.status == 0 else { throw UpdateError.badArchive(unzip.output.trimmingCharacters(in: .whitespacesAndNewlines)) }
        let apps = (try? FileManager.default.contentsOfDirectory(at: extracted, includingPropertiesForKeys: nil))?.filter { $0.pathExtension == "app" } ?? []
        guard apps.count == 1, let app = apps.first else { throw UpdateError.badArchive("It does not hold exactly one app.") }

        try verify(app, expecting: release.version)
        return StagedUpdate(version: release.version, appURL: app, folder: folder)
    }

    /// The checks that decide whether a downloaded app may replace this one.
    func verify(_ app: URL, expecting version: SemanticVersion) throws {
        let plist = app.appendingPathComponent("Contents/Info.plist")
        guard let info = (try? Data(contentsOf: plist)).flatMap({ try? PropertySerialization.dictionary($0) }) else { throw UpdateError.wrongApp("It has no Info.plist.") }
        guard info["CFBundleIdentifier"] as? String == bundleIdentifier else { throw UpdateError.wrongApp("It has another identifier.") }
        guard let shown = (info["CFBundleShortVersionString"] as? String).flatMap(SemanticVersion.init), shown == version else {
            throw UpdateError.wrongApp("Its version is not the one announced.")
        }
        guard shown > currentVersion else { throw UpdateError.notNewer }
        guard let executable = info["CFBundleExecutable"] as? String,
              FileManager.default.isExecutableFile(atPath: app.appendingPathComponent("Contents/MacOS/\(executable)").path) else {
            throw UpdateError.wrongApp("It has no program in it.")
        }
        let check = Run.program("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
        guard check.status == 0 else { throw UpdateError.signatureInvalid }
    }

    // MARK: Putting it in place

    /// Whether this process may replace the app at `installURL` (its folder must be writable by the user).
    public static func canReplace(_ installURL: URL) -> Bool {
        let fm = FileManager.default
        return fm.isWritableFile(atPath: installURL.deletingLastPathComponent().path) && fm.isDeletableFile(atPath: installURL.path)
    }

    /// The program that does the swap once the running app has quit. It waits for that process to end, keeps the old copy aside, puts the
    /// new one in its place, and puts the old one back if anything goes wrong.
    static let swapScript = """
    #!/bin/bash
    # usage: swap.sh <pid to wait for> <new app> <installed app> <relaunch: 1 or 0>
    PID="$1"; NEW="$2"; DEST="$3"; RELAUNCH="$4"
    for i in $(seq 1 240); do kill -0 "$PID" 2>/dev/null || break; sleep 0.5; done
    if kill -0 "$PID" 2>/dev/null; then exit 2; fi
    BACKUP="${DEST}.previous"
    rm -rf "$BACKUP"
    mv "$DEST" "$BACKUP" || exit 3
    if /usr/bin/ditto "$NEW" "$DEST" && /usr/bin/codesign --verify --deep --strict "$DEST"; then
      /usr/bin/xattr -dr com.apple.quarantine "$DEST" 2>/dev/null
      rm -rf "$BACKUP"
      [ "$RELAUNCH" = "1" ] && /usr/bin/open "$DEST"
      exit 0
    else
      rm -rf "$DEST"
      mv "$BACKUP" "$DEST"
      [ "$RELAUNCH" = "1" ] && /usr/bin/open "$DEST"
      exit 4
    fi
    """

    /// Starts the swap. It runs on after this process has quit; `waitingFor` is this process's id.
    /// With `wait`, runs it to the end here instead (tests, where the process to wait for is not running).
    @discardableResult
    public func install(_ staged: StagedUpdate, replacing installURL: URL, waitingFor pid: Int32, relaunch: Bool, wait: Bool = false) throws -> Int32? {
        guard Self.canReplace(installURL) else { throw UpdateError.notWritable }
        let script = staged.folder.appendingPathComponent("swap.sh")
        do {
            try Self.swapScript.write(to: script, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        } catch { throw UpdateError.installFailed(error.localizedDescription) }
        if wait {
            let result = Run.program("/bin/bash", [script.path, String(pid), staged.appURL.path, installURL.path, relaunch ? "1" : "0"])
            guard result.status == 0 else { throw UpdateError.installFailed("Step \(result.status) of the swap failed.") }
            return result.status
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [script.path, String(pid), staged.appURL.path, installURL.path, relaunch ? "1" : "0"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { throw UpdateError.installFailed(error.localizedDescription) }
        return nil
    }
}

enum PropertySerialization {
    static func dictionary(_ data: Data) throws -> [String: Any] {
        guard let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { throw UpdateError.badFeed }
        return plist
    }
}
