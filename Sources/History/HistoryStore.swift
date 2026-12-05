import Foundation

/// The saved captures, on disk. One folder per entry (`<id>/entry.json`, `image.png`, `thumb.jpg`, and `project.deck` when editable),
/// so there is no shared index file that could be damaged: a folder that cannot be read is skipped, and the rest are unaffected.
/// Nothing is read until first used, nothing runs on a timer, and all file work happens on this actor, off the main thread.
public actor HistoryStore {
    public nonisolated let directory: URL
    private var loaded: [UUID: HistoryEntry]?
    private let fm = FileManager.default

    public init(directory: URL) { self.directory = directory }

    /// `~/Library/Application Support/CaptureDeck/History`.
    public static var standardDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("CaptureDeck/History", isDirectory: true)
    }

    // MARK: Paths

    public nonisolated func folder(for id: UUID) -> URL { directory.appendingPathComponent(id.uuidString, isDirectory: true) }
    public nonisolated func imageURL(_ id: UUID) -> URL { folder(for: id).appendingPathComponent("image.png") }
    public nonisolated func thumbnailURL(_ id: UUID) -> URL { folder(for: id).appendingPathComponent("thumb.jpg") }
    public nonisolated func projectURL(_ id: UUID) -> URL { folder(for: id).appendingPathComponent("project.deck") }
    private func metaURL(_ id: UUID) -> URL { folder(for: id).appendingPathComponent("entry.json") }

    // MARK: Reading

    private func ensureLoaded() -> [UUID: HistoryEntry] {
        if let loaded { return loaded }
        var result: [UUID: HistoryEntry] = [:]
        let folders = (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for folder in folders {
            guard let id = UUID(uuidString: folder.lastPathComponent) else { continue }
            if let data = try? Data(contentsOf: folder.appendingPathComponent("entry.json")),
               let entry = try? Self.decoder.decode(HistoryEntry.self, from: data), entry.id == id,
               fm.fileExists(atPath: folder.appendingPathComponent("image.png").path) {
                result[id] = entry
            } else {
                try? fm.removeItem(at: folder)            // half-written or damaged: nothing worth keeping
            }
        }
        loaded = result
        return result
    }

    /// Newest first.
    public func entries() -> [HistoryEntry] { ensureLoaded().values.sorted { $0.date > $1.date } }
    public func entry(_ id: UUID) -> HistoryEntry? { ensureLoaded()[id] }
    public func count() -> Int { ensureLoaded().count }
    public func totalBytes() -> Int { ensureLoaded().values.reduce(0) { $0 + $1.bytes } }

    /// Entries whose title or recognised text contains every word of `query` (case and accents ignored). Empty = all.
    public func search(_ query: String) -> [HistoryEntry] {
        let words = Self.fold(query).split(separator: " ").map(String.init)
        guard !words.isEmpty else { return entries() }
        return entries().filter { entry in
            let haystack = Self.fold(entry.title + " " + (entry.text ?? ""))
            return words.allSatisfy { haystack.contains($0) }
        }
    }

    private static func fold(_ text: String) -> String { text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }

    // MARK: Writing

    /// Saves a new capture. `png` and `thumbnail` are already encoded (the caller does that off the main thread too).
    @discardableResult
    public func add(id: UUID = UUID(), title: String, width: Int, height: Int, png: Data, thumbnail: Data, project: Data? = nil,
                    text: String? = nil, scale: Double = 2, date: Date = Date()) throws -> HistoryEntry {
        var all = ensureLoaded()
        let folder = folder(for: id)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            try png.write(to: imageURL(id), options: .atomic)
            try thumbnail.write(to: thumbnailURL(id), options: .atomic)
            if let project { try project.write(to: projectURL(id), options: .atomic) }
            let entry = HistoryEntry(id: id, date: date, title: title, width: width, height: height, hasProject: project != nil,
                                     bytes: png.count + thumbnail.count + (project?.count ?? 0), text: text, scale: scale)
            try Self.encoder.encode(entry).write(to: metaURL(id), options: .atomic)
            all[id] = entry
            loaded = all
            return entry
        } catch {
            try? fm.removeItem(at: folder)
            throw error
        }
    }

    /// After the user edited a capture: replaces what is kept for it. With `project` nil the editable project is dropped
    /// (the picture in `png` is then the finished, flattened result).
    public func update(_ id: UUID, png: Data?, thumbnail: Data?, project: Data?, width: Int?, height: Int?) throws {
        var all = ensureLoaded()
        guard var entry = all[id] else { return }
        if let png { try png.write(to: imageURL(id), options: .atomic) }
        if let thumbnail { try thumbnail.write(to: thumbnailURL(id), options: .atomic) }
        if let project { try project.write(to: projectURL(id), options: .atomic) } else { try? fm.removeItem(at: projectURL(id)) }
        entry.hasProject = project != nil
        if let width { entry.width = width }
        if let height { entry.height = height }
        entry.bytes = Self.size(of: folder(for: id), except: metaURL(id))
        try Self.encoder.encode(entry).write(to: metaURL(id), options: .atomic)
        all[id] = entry
        loaded = all
    }

    public func setText(_ text: String, for id: UUID) {
        var all = ensureLoaded()
        guard var entry = all[id] else { return }
        entry.text = text
        guard (try? Self.encoder.encode(entry).write(to: metaURL(id), options: .atomic)) != nil else { return }
        all[id] = entry
        loaded = all
    }

    public func rename(_ id: UUID, to title: String) {
        var all = ensureLoaded()
        guard var entry = all[id] else { return }
        entry.title = title
        guard (try? Self.encoder.encode(entry).write(to: metaURL(id), options: .atomic)) != nil else { return }
        all[id] = entry
        loaded = all
    }

    public func delete(_ id: UUID) {
        var all = ensureLoaded()
        try? fm.removeItem(at: folder(for: id))
        all[id] = nil
        loaded = all
    }

    public func clear() {
        _ = ensureLoaded()
        try? fm.removeItem(at: directory)
        loaded = [:]
    }

    /// Removes the oldest entries until the limits are met. Returns how many were removed.
    @discardableResult
    public func prune(_ limits: HistoryLimits, now: Date = Date()) -> Int {
        var all = ensureLoaded()
        var removed = 0
        func drop(_ entry: HistoryEntry) { try? fm.removeItem(at: folder(for: entry.id)); all[entry.id] = nil; removed += 1 }
        if limits.maxAgeDays > 0 {
            let cutoff = now.addingTimeInterval(-Double(limits.maxAgeDays) * 86_400)
            all.values.filter { $0.date < cutoff }.forEach(drop)
        }
        var oldestFirst = all.values.sorted { $0.date < $1.date }
        if limits.maxItems > 0 { while oldestFirst.count > limits.maxItems { drop(oldestFirst.removeFirst()) } }
        if limits.maxMegabytes > 0 {
            var total = oldestFirst.reduce(0) { $0 + $1.bytes }
            // The newest capture always stays, even when it alone is over the limit.
            while total > limits.maxMegabytes * 1_048_576, oldestFirst.count > 1 { let victim = oldestFirst.removeFirst(); total -= victim.bytes; drop(victim) }
        }
        loaded = all
        return removed
    }

    // MARK: Helpers

    private static func size(of folder: URL, except: URL) -> Int {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.filter { $0 != except }.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    private static let encoder: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .secondsSince1970; return e }()
    private static let decoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .secondsSince1970; return d }()
}
