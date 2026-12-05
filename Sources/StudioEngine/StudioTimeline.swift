import Foundation

/// A stretch of the original video, in seconds from its start.
public struct TimeSpan: Codable, Equatable, Hashable, Sendable {
    public var start: Double
    public var end: Double

    public init(_ start: Double, _ end: Double) {
        self.start = start
        self.end = max(start, end)
    }

    public var duration: Double { end - start }
    public var isEmpty: Bool { duration <= 0.0005 }
    public func contains(_ time: Double) -> Bool { time >= start && time <= end }

    /// The part two spans share, or nil if they only touch or do not meet.
    public func overlap(_ other: TimeSpan) -> TimeSpan? {
        let low = max(start, other.start), high = min(end, other.end)
        return high - low > 0.0005 ? TimeSpan(low, high) : nil
    }
}

/// A stretch played faster or slower than normal.
public struct SpeedSegment: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var span: TimeSpan
    /// 1 is normal speed, 2 is twice as fast, 0.5 is half as fast.
    public var factor: Double

    public init(id: UUID = UUID(), span: TimeSpan, factor: Double) {
        self.id = id
        self.span = span
        self.factor = factor
    }
}

/// Everything the user did to the video's timing: where it starts and ends, what is cut out, what is sped up or slowed down,
/// and where it was split into clips. The video file itself is never touched.
/// All times are in seconds of the ORIGINAL video, so an edit stays in place when others are made.
public struct EditTimeline: Codable, Equatable, Sendable {
    public static let minimumSpeed = 0.25
    public static let maximumSpeed = 10.0
    /// Shortest piece an edit may leave behind. Smaller than a frame is not editable.
    public static let minimumPiece = 0.1

    public var sourceDuration: Double
    public private(set) var trim: TimeSpan
    /// Removed stretches, sorted and never overlapping, all inside the trim.
    public private(set) var cuts: [TimeSpan] = []
    /// Sorted, never overlapping.
    public private(set) var speeds: [SpeedSegment] = []
    /// Boundaries between clips, sorted. They change nothing about the result; they give edits something to select.
    public private(set) var splits: [Double] = []

    public init(sourceDuration: Double) {
        self.sourceDuration = max(0, sourceDuration)
        trim = TimeSpan(0, max(0, sourceDuration))
    }

    // MARK: Reading

    /// True when nothing has been changed, so the original can be exported as it is.
    public var isUnedited: Bool { cuts.isEmpty && speeds.isEmpty && trim == TimeSpan(0, sourceDuration) }

    /// What remains after the trim and the cuts, in order.
    public var keptSpans: [TimeSpan] {
        var result: [TimeSpan] = []
        var cursor = trim.start
        for cut in cuts {
            if cut.start - cursor > 0.0005 { result.append(TimeSpan(cursor, cut.start)) }
            cursor = max(cursor, cut.end)
        }
        if trim.end - cursor > 0.0005 { result.append(TimeSpan(cursor, trim.end)) }
        return result
    }

    /// The pieces the user can select: what remains, divided at the splits.
    public var clips: [TimeSpan] {
        var result: [TimeSpan] = []
        for span in keptSpans {
            var cursor = span.start
            for split in splits where split > span.start + 0.0005 && split < span.end - 0.0005 {
                result.append(TimeSpan(cursor, split))
                cursor = split
            }
            result.append(TimeSpan(cursor, span.end))
        }
        return result
    }

    /// The clip holding `time`, if it is in one.
    public func clip(at time: Double) -> TimeSpan? { clips.first { time >= $0.start && time < $0.end } ?? clips.last { $0.end == time } }

    public func speed(at time: Double) -> Double {
        speeds.last { $0.span.start <= time && time < $0.span.end }?.factor ?? 1
    }

    // MARK: Editing

    public mutating func setTrim(_ span: TimeSpan) {
        let start = min(max(0, span.start), sourceDuration)
        let end = min(max(start, span.end), sourceDuration)
        guard end - start >= Self.minimumPiece else { return }
        trim = TimeSpan(start, end)
        cuts = cuts.compactMap { $0.overlap(trim) }
        splits = splits.filter { $0 > trim.start && $0 < trim.end }
    }

    /// Divides the clip under `time` in two. Returns false if that would leave a piece that is too short.
    @discardableResult
    public mutating func split(at time: Double) -> Bool {
        guard let clip = clip(at: time), time - clip.start >= Self.minimumPiece, clip.end - time >= Self.minimumPiece else { return false }
        splits = (splits + [time]).sorted()
        return true
    }

    /// Takes a stretch out. Later footage moves up to close the gap.
    public mutating func cut(_ span: TimeSpan) {
        guard let inside = span.overlap(trim) else { return }
        cuts = Self.merged(cuts + [inside])
        splits = splits.filter { split in !cuts.contains { split > $0.start && split < $0.end } }
        speeds = speeds.compactMap { segment in
            guard let remaining = segment.span.overlap(trim) else { return nil }
            var copy = segment; copy.span = remaining; return copy
        }
    }

    /// Puts a cut-out stretch back. `time` can be anywhere inside it.
    public mutating func restore(at time: Double) {
        cuts.removeAll { $0.contains(time) }
    }

    /// Plays a stretch at `factor` times normal speed. 1 returns it to normal. Anything that was set there before is replaced.
    public mutating func setSpeed(_ factor: Double, over span: TimeSpan) {
        guard let range = span.overlap(TimeSpan(0, sourceDuration)) else { return }
        let factor = min(max(factor, Self.minimumSpeed), Self.maximumSpeed)
        var next: [SpeedSegment] = []
        for segment in speeds {
            guard segment.span.overlap(range) != nil else { next.append(segment); continue }
            if range.start - segment.span.start > 0.0005 { var left = segment; left.span = TimeSpan(segment.span.start, range.start); next.append(left) }
            if segment.span.end - range.end > 0.0005 { var right = segment; right.id = UUID(); right.span = TimeSpan(range.end, segment.span.end); next.append(right) }
        }
        if abs(factor - 1) > 0.0005 { next.append(SpeedSegment(span: range, factor: factor)) }
        speeds = Self.mergedSpeeds(next.sorted { $0.span.start < $1.span.start })
    }

    private static func merged(_ spans: [TimeSpan]) -> [TimeSpan] {
        var result: [TimeSpan] = []
        for span in spans.sorted(by: { $0.start < $1.start }) where !span.isEmpty {
            if let last = result.last, span.start <= last.end + 0.0005 { result[result.count - 1].end = max(last.end, span.end) } else { result.append(span) }
        }
        return result
    }

    /// Neighbours with the same speed become one segment.
    private static func mergedSpeeds(_ segments: [SpeedSegment]) -> [SpeedSegment] {
        var result: [SpeedSegment] = []
        for segment in segments {
            if let last = result.last, abs(last.factor - segment.factor) < 0.0005, abs(last.span.end - segment.span.start) < 0.0005 {
                result[result.count - 1].span.end = segment.span.end
            } else { result.append(segment) }
        }
        return result
    }

    // MARK: Results

    public var mapping: TimelineMapping { TimelineMapping(timeline: self) }

    /// How long the edited video lasts.
    public var editedDuration: Double { mapping.duration }
}

/// One stretch of the original that appears, unbroken and at one speed, in the edited video.
public struct TimelinePiece: Equatable, Sendable {
    public let source: TimeSpan
    /// Where it starts in the edited video.
    public let start: Double
    public let factor: Double
    public var duration: Double { source.duration / factor }
    public var end: Double { start + duration }
}

/// The two-way translation between the original video's clock and the edited video's clock.
public struct TimelineMapping: Equatable, Sendable {
    public let pieces: [TimelinePiece]
    public var duration: Double { pieces.last?.end ?? 0 }

    public init(timeline: EditTimeline) {
        var result: [TimelinePiece] = []
        var cursor = 0.0
        for kept in timeline.keptSpans {
            var edges: Set<Double> = [kept.start, kept.end]
            for segment in timeline.speeds {
                if segment.span.start > kept.start, segment.span.start < kept.end { edges.insert(segment.span.start) }
                if segment.span.end > kept.start, segment.span.end < kept.end { edges.insert(segment.span.end) }
            }
            let sorted = edges.sorted()
            for index in 0..<(sorted.count - 1) {
                let span = TimeSpan(sorted[index], sorted[index + 1])
                guard !span.isEmpty else { continue }
                let factor = timeline.speed(at: (span.start + span.end) / 2)
                if let last = result.last, abs(last.factor - factor) < 0.0005, abs(last.source.end - span.start) < 0.0005 {
                    result[result.count - 1] = TimelinePiece(source: TimeSpan(last.source.start, span.end), start: last.start, factor: factor)
                    cursor = result[result.count - 1].end
                } else {
                    let piece = TimelinePiece(source: span, start: cursor, factor: factor)
                    result.append(piece)
                    cursor = piece.end
                }
            }
        }
        pieces = result
    }

    /// Where a moment of the original falls in the edited video. A moment that was cut out gives the next moment that remains.
    public func editedTime(forSource time: Double) -> Double {
        for piece in pieces {
            if time < piece.source.start { return piece.start }
            if time <= piece.source.end { return piece.start + (time - piece.source.start) / piece.factor }
        }
        return duration
    }

    /// Whether this moment of the original is part of the edited video.
    public func isKept(source time: Double) -> Bool { pieces.contains { time >= $0.source.start && time <= $0.source.end } }

    /// Which moment of the original is on screen at this moment of the edited video.
    public func sourceTime(forEdited time: Double) -> Double {
        guard let first = pieces.first else { return 0 }
        if time <= 0 { return first.source.start }
        for piece in pieces where time <= piece.end { return piece.source.start + (time - piece.start) * piece.factor }
        return pieces.last?.source.end ?? 0
    }
}
