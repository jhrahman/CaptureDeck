import Foundation

/// The stamps used most recently, newest first. Pictures the user imported are not listed here (they have their own page).
public struct RecentStamps: Codable, Equatable, Sendable {
    public private(set) var items: [StampContent]
    public var limit: Int { didSet { limit = Self.clamp(limit); trim() } }

    public static let maxLimit = 40

    public init(items: [StampContent] = [], limit: Int = 12) {
        self.limit = Self.clamp(limit)
        self.items = items.filter(Self.isListable)
        trim()
    }

    private static func clamp(_ limit: Int) -> Int { min(max(limit, 0), maxLimit) }
    private static func isListable(_ content: StampContent) -> Bool { if case .image = content { false } else { true } }
    private mutating func trim() { if items.count > limit { items.removeLast(items.count - limit) } }

    /// Puts `content` first, once.
    public mutating func record(_ content: StampContent) {
        guard Self.isListable(content), limit > 0 else { return }
        items.removeAll { $0 == content }
        items.insert(content, at: 0)
        trim()
    }

    public mutating func clear() { items = [] }

    /// JSON for a hidden setting.
    public var json: String { (try? JSONEncoder().encode(items)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]" }

    public init(json: String, limit: Int) {
        let decoded = (try? JSONDecoder().decode([StampContent].self, from: Data(json.utf8))) ?? []
        self.init(items: decoded, limit: limit)
    }
}

/// The user's own stamp pictures, kept as small PNG files in a folder (not in the preferences file).
public struct CustomStampStore: Sendable {
    public let directory: URL

    public init(directory: URL) { self.directory = directory }

    /// `~/Library/Application Support/CaptureDeck/Stamps`.
    public static var standard: CustomStampStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return CustomStampStore(directory: base.appendingPathComponent("CaptureDeck/Stamps", isDirectory: true))
    }

    private func fileURL(for data: Data) -> URL { directory.appendingPathComponent(Self.name(for: data) + ".png") }

    /// A stable short name from the picture's bytes (FNV-1a), so adding the same picture twice keeps one file.
    static func name(for data: Data) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in data { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        return String(hash, radix: 16)
    }

    /// Every stamp, oldest first.
    public func all() -> [Data] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.creationDateKey, .contentModificationDateKey])) ?? []
        let pngs = files.filter { $0.pathExtension == "png" }
        let dated = pngs.map { url -> (URL, Date) in
            let values = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
            return (url, values?.creationDate ?? values?.contentModificationDate ?? .distantPast)
        }
        return dated.sorted { $0.1 != $1.1 ? $0.1 < $1.1 : $0.0.lastPathComponent < $1.0.lastPathComponent }
            .compactMap { try? Data(contentsOf: $0.0) }
    }

    /// Saves `data` (a PNG). False if the folder or file could not be written.
    @discardableResult
    public func add(_ data: Data) -> Bool {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: fileURL(for: data), options: .atomic)
            return true
        } catch { return false }
    }

    public func remove(_ data: Data) { try? FileManager.default.removeItem(at: fileURL(for: data)) }

    /// Moves pictures saved by an earlier version (in the preferences) into the folder. Returns true when all were written, so the caller may drop the old copy.
    public func migrate(_ legacy: [Data]) -> Bool {
        legacy.map { add($0) }.allSatisfy { $0 }
    }
}
