import Foundation

/// One saved capture. Its files live in a folder named after `id`.
public struct HistoryEntry: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var date: Date
    public var title: String
    /// Pixels of the picture as saved.
    public var width: Int
    public var height: Int
    /// True when an editable project (`project.deck`) is kept next to the picture.
    public var hasProject: Bool
    /// Pixels per point of the display it was captured on (2 on Retina).
    public var scale: Double
    /// Disk space this entry uses.
    public var bytes: Int
    /// Text read from the picture (for searching), when the user allows it.
    public var text: String?

    public init(id: UUID = UUID(), date: Date = Date(), title: String, width: Int, height: Int, hasProject: Bool = false, bytes: Int = 0, text: String? = nil, scale: Double = 2) {
        (self.id, self.date, self.title, self.width, self.height, self.hasProject, self.bytes, self.text, self.scale) = (id, date, title, width, height, hasProject, bytes, text, scale)
    }
}

/// How much history to keep. A value of 0 means "no limit" for that measure.
public struct HistoryLimits: Equatable, Sendable {
    public var maxItems: Int
    public var maxAgeDays: Int
    public var maxMegabytes: Int

    public init(maxItems: Int = 100, maxAgeDays: Int = 30, maxMegabytes: Int = 500) {
        (self.maxItems, self.maxAgeDays, self.maxMegabytes) = (max(maxItems, 0), max(maxAgeDays, 0), max(maxMegabytes, 0))
    }
}
