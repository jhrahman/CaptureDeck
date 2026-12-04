import CryptoKit
import Foundation

/// A published release of the app, as GitHub describes it.
public struct ReleaseInfo: Equatable, Sendable {
    public struct Asset: Equatable, Sendable {
        public let name: String
        public let url: URL
        public let size: Int
    }

    public let tag: String
    public let version: SemanticVersion
    public let notes: String
    /// The release's page, for reading more or installing by hand.
    public let pageURL: URL?
    public let assets: [Asset]

    public static let archiveName = "CaptureDeck.zip"
    public static let checksumsName = "SHA256SUMS.txt"

    public var archive: Asset? { assets.first { $0.name == Self.archiveName } }
    public var checksums: Asset? { assets.first { $0.name == Self.checksumsName } }

    /// Reads the JSON GitHub returns for `releases/latest`. Drafts and pre-releases are not updates.
    public static func parse(_ data: Data) throws -> ReleaseInfo {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String, let version = SemanticVersion(tag) else { throw UpdateError.badFeed }
        if json["draft"] as? Bool == true || json["prerelease"] as? Bool == true { throw UpdateError.noRelease }
        let assets = (json["assets"] as? [[String: Any]] ?? []).compactMap { entry -> Asset? in
            guard let name = entry["name"] as? String, let text = entry["browser_download_url"] as? String, let url = URL(string: text) else { return nil }
            return Asset(name: name, url: url, size: entry["size"] as? Int ?? 0)
        }
        return ReleaseInfo(tag: tag, version: version, notes: json["body"] as? String ?? "",
                           pageURL: (json["html_url"] as? String).flatMap(URL.init(string:)), assets: assets)
    }

    /// Only GitHub may serve an update, and only over https. (`allowFiles` is for tests.)
    public static func isTrusted(_ url: URL, allowFiles: Bool = false) -> Bool {
        if allowFiles, url.isFileURL { return true }
        guard url.scheme == "https", let host = url.host?.lowercased() else { return false }
        return host == "github.com" || host.hasSuffix(".github.com") || host == "githubusercontent.com" || host.hasSuffix(".githubusercontent.com")
    }
}

public enum UpdateError: Error, Equatable, Sendable {
    case badFeed, noRelease, missingAsset(String), untrustedSource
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
        case .noRelease: "No release was found."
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
