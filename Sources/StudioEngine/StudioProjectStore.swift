import CryptoKit
import Foundation

/// What is remembered about an edited video: the edits, never the video itself. Opening the same file again brings the edits back.
public struct StudioProject: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    public var version = StudioProject.currentVersion
    public var sourcePath: String
    /// A changed length means the file was replaced, so the saved edits no longer fit it.
    public var sourceDuration: Double
    public var timeline: EditTimeline
}

public struct StudioProjectStore: Sendable {
    public let directory: URL

    public init(directory: URL = StudioProjectStore.standardDirectory) { self.directory = directory }

    public static var standardDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CaptureDeck", isDirectory: true).appendingPathComponent("Studio", isDirectory: true)
    }

    func url(for source: URL) -> URL {
        let digest = SHA256.hash(data: Data(source.standardizedFileURL.path.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent("\(digest).studio.json")
    }

    /// The saved edits for `source`, if there are some that still fit a video of this length.
    public func load(for source: URL, duration: Double) -> EditTimeline? {
        guard let data = try? Data(contentsOf: url(for: source)),
              let project = try? JSONDecoder().decode(StudioProject.self, from: data),
              project.version <= StudioProject.currentVersion,
              project.sourcePath == source.standardizedFileURL.path,
              abs(project.sourceDuration - duration) < 0.05 else { return nil }
        return project.timeline
    }

    /// Throws away the edits kept for `source` (its recording was saved or discarded).
    public func forget(for source: URL) { try? FileManager.default.removeItem(at: url(for: source)) }

    /// Saves the edits, or forgets them when there are none. Safe to call from any thread.
    public func save(_ timeline: EditTimeline, for source: URL) {
        let file = url(for: source)
        if timeline.isUnedited && timeline.splits.isEmpty { try? FileManager.default.removeItem(at: file); return }
        let project = StudioProject(sourcePath: source.standardizedFileURL.path, sourceDuration: timeline.sourceDuration, timeline: timeline)
        guard let data = try? JSONEncoder().encode(project) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }
}
