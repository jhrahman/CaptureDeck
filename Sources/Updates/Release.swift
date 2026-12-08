import CryptoKit
import Foundation

/// A published release of the app.
public struct ReleaseInfo: Equatable, Sendable {
    public struct Asset: Equatable, Sendable {
        public let name: String
        public let url: URL
    }

    public let tag: String
    public let version: SemanticVersion
    /// The release's page, for reading more or installing by hand.
    public let pageURL: URL?
    public let assets: [Asset]

    public static let archiveName = "CaptureDeck.zip"
    public static let checksumsName = "SHA256SUMS.txt"
    /// A small file published with every release that names its version. It is fetched as an ordinary download, which does not count
    /// against the hourly limit GitHub puts on its API (shared by everyone behind one internet address).
    public static let feedName = "update.json"

    public var archive: Asset? { assets.first { $0.name == Self.archiveName } }
    public var checksums: Asset? { assets.first { $0.name == Self.checksumsName } }

    public static func feedURL(repository: String) -> URL? { URL(string: "https://github.com/\(repository)/releases/latest/download/\(feedName)") }
    public static func releasesPage(repository: String) -> URL? { URL(string: "https://github.com/\(repository)/releases/latest") }

    /// Reads the feed: `{"version":"0.5.1","minimumSystemVersion":"13.0"}`. The feed only names a version, never an address: where to
    /// download from is worked out here. Nil when the release needs a newer macOS than `system`, so it is not offered.
    public static func parseFeed(_ data: Data, repository: String, system: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) throws -> ReleaseInfo? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let text = json["version"] as? String, let version = SemanticVersion(text), version.prerelease == nil else { throw UpdateError.badFeed }
        if let needed = (json["minimumSystemVersion"] as? String).flatMap(SemanticVersion.init) {
            let this = SemanticVersion("\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)")
            if let this, this < needed { return nil }
        }
        let tag = "v\(version)"
        let assets = [archiveName, checksumsName].compactMap { name in
            URL(string: "https://github.com/\(repository)/releases/download/\(tag)/\(name)").map { Asset(name: name, url: $0) }
        }
        return ReleaseInfo(tag: tag, version: version, pageURL: URL(string: "https://github.com/\(repository)/releases/tag/\(tag)"), assets: assets)
    }

    /// What the answer to the feed request means. A missing feed is a fault to report, never "up to date".
    public static func read(status: Int, data: Data, from url: URL?, repository: String) throws -> ReleaseInfo? {
        switch status {
        case 200:
            guard let url, isTrusted(url) else { throw UpdateError.untrustedSource }
            guard data.count < 65_536 else { throw UpdateError.badFeed }
            return try parseFeed(data, repository: repository)
        case 404: throw UpdateError.missingFeed
        case 403, 429: throw UpdateError.rateLimited
        default: throw UpdateError.network("GitHub answered \(status).")
        }
    }

    /// Only GitHub may serve an update, and only over https. (`allowFiles` is for tests.)
    public static func isTrusted(_ url: URL, allowFiles: Bool = false) -> Bool {
        if allowFiles, url.isFileURL { return true }
        guard url.scheme == "https", let host = url.host?.lowercased() else { return false }
        return host == "github.com" || host.hasSuffix(".github.com") || host == "githubusercontent.com" || host.hasSuffix(".githubusercontent.com")
    }
}

public enum UpdateError: Error, Equatable, Sendable {
    case badFeed, missingFeed, missingAsset(String), untrustedSource
    case network(String)
    case rateLimited
    case checksumMissing, checksumMismatch
    case badArchive(String)
    case wrongApp(String)
    case notNewer
    case signatureInvalid
    case notWritable
    case installFailed(String)

    public var message: String {
        switch self {
        case .badFeed: "The update information could not be read."
        case .missingFeed: "The latest release has no update information."
        case .missingAsset(let name): "The release has no \(name)."
        case .untrustedSource: "The update is not from GitHub, so it was refused."
        case .network(let why): "Could not reach GitHub. \(why)"
        case .rateLimited: "GitHub asked for a pause. Try again in a while."
        case .checksumMissing: "The release has no checksum to check the download against, so it was not installed."
        case .checksumMismatch: "The download did not match its published checksum, so it was not installed."
        case .badArchive(let why): "The download could not be opened. \(why)"
        case .wrongApp(let why): "The download is not CaptureDeck. \(why)"
        case .notNewer: "The download is not newer than this version."
        case .signatureInvalid: "The downloaded app's signature is not valid, so it was not installed."
        case .notWritable: "CaptureDeck is somewhere it cannot replace itself. Download the new version and install it by hand."
        case .installFailed(let why): "The update could not be installed. \(why)"
        }
    }
}

public enum Checksums {
    /// The SHA-256 listed for `name` in a `shasum -a 256` file ("<hash>  <name>" per line).
    public static func expected(for name: String, in text: String) -> String? {
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count == 2 else { continue }
            let file = parts[1].hasPrefix("*") ? String(parts[1].dropFirst()) : String(parts[1])
            if file == name { return parts[0].lowercased() }
        }
        return nil
    }

    /// The SHA-256 of a file, read in pieces so a big download never sits in memory.
    public static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
