import Foundation

/// The last videos opened or saved in Studio, by name and place only. Nothing is copied, so this costs a few hundred bytes, and a video that
/// has been moved or deleted drops out of the list by itself.
public struct RecentVideos: Sendable {
    public struct Item: Codable, Equatable, Sendable, Identifiable {
        public var path: String
        public var date: Date
        public var id: String { path }
        public var url: URL { URL(fileURLWithPath: path) }
        public var title: String { url.deletingPathExtension().lastPathComponent }
    }

    public static let limit = 12
    public let file: URL

    public init(file: URL = StudioProjectStore.standardDirectory.appendingPathComponent("recent.json")) { self.file = file }

    /// Newest first, only files that still exist.
    public func items() -> [Item] {
        guard let data = try? Data(contentsOf: file), let all = try? JSONDecoder().decode([Item].self, from: data) else { return [] }
        return all.filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Puts `url` at the top (once), and keeps the newest `limit`.
    public func add(_ url: URL, date: Date = Date()) {
        let path = url.standardizedFileURL.path
        var all = items().filter { $0.path != path }
        all.insert(Item(path: path, date: date), at: 0)
        write(Array(all.prefix(Self.limit)))
    }

    public func clear() { try? FileManager.default.removeItem(at: file) }

    private func write(_ items: [Item]) {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }
}
