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

/// A held picture: the frame at `at` stays on screen for `duration` seconds before the video carries on. The sound is silent meanwhile.
public struct Freeze: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var at: Double
    public var duration: Double

    public static let shortest = 0.25
    public static let longest = 30.0

    public init(id: UUID = UUID(), at: Double, duration: Double) {
        self.id = id
        self.at = max(0, at)
        self.duration = min(max(duration, Self.shortest), Self.longest)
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
    /// Held pictures, sorted by time, each inside what remains of the video.
    public private(set) var freezes: [Freeze] = []

    /// Where one clip ends and the next begins when the video is made of several. Like a split, but it cannot be removed.
    public private(set) var boundaries: [Double] = []

    /// Blended joins, one at most where each clip begins.
    public private(set) var transitions: [ClipTransition] = []

    private enum CodingKeys: String, CodingKey { case sourceDuration, trim, cuts, speeds, splits, freezes, boundaries, transitions }

    // Saved edits from before freezes existed have no `freezes`: they still load, with none.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sourceDuration = try c.decode(Double.self, forKey: .sourceDuration)
        trim = try c.decode(TimeSpan.self, forKey: .trim)
        cuts = try c.decodeIfPresent([TimeSpan].self, forKey: .cuts) ?? []
        speeds = try c.decodeIfPresent([SpeedSegment].self, forKey: .speeds) ?? []
        splits = try c.decodeIfPresent([Double].self, forKey: .splits) ?? []
        freezes = try c.decodeIfPresent([Freeze].self, forKey: .freezes) ?? []
        boundaries = try c.decodeIfPresent([Double].self, forKey: .boundaries) ?? []
        transitions = try c.decodeIfPresent([ClipTransition].self, forKey: .transitions) ?? []
    }

    public init(sourceDuration: Double) {
        self.sourceDuration = max(0, sourceDuration)
        trim = TimeSpan(0, max(0, sourceDuration))
    }

    // MARK: Reading

    /// True when nothing has been changed, so the original can be exported as it is.
    public var isUnedited: Bool { cuts.isEmpty && speeds.isEmpty && freezes.isEmpty && transitions.isEmpty && trim == TimeSpan(0, sourceDuration) }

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
            for split in (splits + boundaries).sorted() where split > cursor + 0.0005 && split < span.end - 0.0005 {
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

    /// Whether what is just before and just after `time` both remain.
    public func isKeptAround(_ time: Double) -> Bool {
        time - 0.01 >= trim.start && time + 0.01 <= trim.end && !cuts.contains { $0.start < time + 0.01 && $0.end > time - 0.01 }
    }

    // MARK: Editing

    public mutating func setTrim(_ span: TimeSpan) {
        let start = min(max(0, span.start), sourceDuration)
        let end = min(max(start, span.end), sourceDuration)
        guard end - start >= Self.minimumPiece else { return }
        trim = TimeSpan(start, end)
        cuts = cuts.compactMap { $0.overlap(trim) }
        splits = splits.filter { $0 > trim.start && $0 < trim.end }
        freezes = freezes.filter { $0.at >= trim.start && $0.at < trim.end }
        dropFreezesInCuts()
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
        dropFreezesInCuts()
    }

    private mutating func dropFreezesInCuts() { freezes = freezes.filter { f in !cuts.contains { f.at > $0.start && f.at < $0.end } } }

    /// Holds the picture at `time` for `duration` seconds. Returns false when `time` is not in what remains of the video.
    @discardableResult
    public mutating func freeze(at time: Double, duration: Double = 2) -> Bool {
        guard time >= trim.start, time < trim.end - 0.05, !cuts.contains(where: { time > $0.start && time < $0.end }) else { return false }
        freezes.removeAll { abs($0.at - time) < Self.minimumPiece }
        freezes = (freezes + [Freeze(at: time, duration: duration)]).sorted { $0.at < $1.at }
        return true
    }

    public mutating func removeFreeze(_ id: UUID) { freezes.removeAll { $0.id == id } }

    public mutating func setFreezeLength(_ duration: Double, for id: UUID) {
        if let index = freezes.firstIndex(where: { $0.id == id }) { freezes[index].duration = min(max(duration, Freeze.shortest), Freeze.longest) }
    }

    /// Puts back whatever was cut out within `span`.
    public mutating func uncut(_ span: TimeSpan) {
        cuts = cuts.flatMap { cut -> [TimeSpan] in
            guard cut.overlap(span) != nil else { return [cut] }
            var left: [TimeSpan] = []
            if span.start - cut.start > 0.0005 { left.append(TimeSpan(cut.start, span.start)) }
            if cut.end - span.end > 0.0005 { left.append(TimeSpan(span.end, cut.end)) }
            return left
        }
    }

    /// Drags one end of a piece to `time`: inwards cuts footage off, outwards brings back what was cut there. The piece never goes
    /// below the shortest length, and never past its own clip's file.
    public mutating func setEdge(of piece: TimeSpan, start: Bool, to time: Double) {
        let lower = ([0] + boundaries).last { $0 <= piece.start + 0.0005 } ?? 0
        let upper = boundaries.first { $0 >= piece.end - 0.0005 } ?? sourceDuration
        if start {
            let target = min(max(time, lower), piece.end - Self.minimumPiece)
            if target > piece.start + 0.0005 { cut(TimeSpan(piece.start, target)) }
            else if target < piece.start - 0.0005, cuts.contains(where: { abs($0.end - piece.start) < 0.001 }) { uncut(TimeSpan(target, piece.start)) }
        } else {
            let target = max(min(time, upper), piece.start + Self.minimumPiece)
            if target < piece.end - 0.0005 { cut(TimeSpan(target, piece.end)) }
            else if target > piece.end + 0.0005, cuts.contains(where: { abs($0.start - piece.end) < 0.001 }) { uncut(TimeSpan(piece.end, target)) }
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

    // MARK: Transitions

    /// The places a transition can go: where each clip after the first begins.
    public var joins: [Double] { Array(clips.dropFirst().map(\.start)) }

    public func transition(at time: Double) -> ClipTransition? { transitions.first { abs($0.at - time) < 0.001 } }

    /// Puts a transition where a clip begins, replaces the one there, or (nil) takes it away.
    public mutating func setTransition(_ kind: TransitionKind?, duration: Double = ClipTransition.standard, at time: Double) {
        transitions.removeAll { abs($0.at - time) < 0.001 }
        if let kind, joins.contains(where: { abs($0 - time) < 0.001 }) {
            transitions = (transitions + [ClipTransition(at: time, kind: kind, duration: duration)]).sorted { $0.at < $1.at }
        }
    }

    public mutating func setTransitions(_ kind: TransitionKind?, duration: Double = ClipTransition.standard) {
        transitions = kind.map { kind in joins.map { ClipTransition(at: $0, kind: kind, duration: duration) } } ?? []
    }

    /// How long a stretch of the source lasts once the speed changes are made.
    func editedLength(_ span: TimeSpan) -> Double {
        var edges: Set<Double> = [span.start, span.end]
        for segment in speeds { for edge in [segment.span.start, segment.span.end] where edge > span.start && edge < span.end { edges.insert(edge) } }
        let sorted = edges.sorted()
        return zip(sorted, sorted.dropFirst()).reduce(0) { $0 + ($1.1 - $1.0) / speed(at: ($1.0 + $1.1) / 2) }
    }

    // MARK: Several clips

    /// The same edits after the clips were added to, removed or rearranged. A trim becomes two cuts first, so it stays with the footage
    /// it was made on.
    public func remapped(_ remap: SequenceRemap) -> EditTimeline {
        var source = self
        if trim.start > 0.0005 { source.cuts = Self.merged(source.cuts + [TimeSpan(0, trim.start)]) }
        if sourceDuration - trim.end > 0.0005 { source.cuts = Self.merged(source.cuts + [TimeSpan(trim.end, sourceDuration)]) }
        var result = EditTimeline(sourceDuration: remap.newDuration)
        result.boundaries = remap.newBoundaries
        result.cuts = Self.merged(source.cuts.flatMap(remap.spans))
        result.speeds = Self.mergedSpeeds(source.speeds.flatMap { segment in
            remap.spans(segment.span).enumerated().map { SpeedSegment(id: $0.offset == 0 ? segment.id : UUID(), span: $0.element, factor: segment.factor) }
        }.sorted { $0.span.start < $1.span.start })
        result.splits = source.splits.compactMap(remap.point).filter { split in split > 0.0005 && split < remap.newDuration - 0.0005 && !result.boundaries.contains { abs($0 - split) < 0.0005 } }.sorted()
        result.freezes = source.freezes.compactMap { freeze in remap.point(freeze.at).map { Freeze(id: freeze.id, at: $0, duration: freeze.duration) } }.sorted { $0.at < $1.at }
        result.dropFreezesInCuts()
        result.transitions = source.transitions.compactMap { item in remap.point(item.at).map { ClipTransition(at: $0, kind: item.kind, duration: item.duration) } }
            .filter { item in result.joins.contains { abs($0 - item.at) < 0.001 } }.sorted { $0.at < $1.at }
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
    /// How this piece is blended in over the end of the one before, if it is: that long, both show.
    public var entry: ClipTransition? = nil
    public var overlap: Double = 0
}

/// The two-way translation between the original video's clock and the edited video's clock.
public struct TimelineMapping: Equatable, Sendable {
    public let pieces: [TimelinePiece]
    public var duration: Double { pieces.last?.end ?? 0 }
    /// A held picture is a piece made from one frame stretched out, so its speed is far below anything a person can choose.
    public static func isHold(_ piece: TimelinePiece) -> Bool { piece.factor < EditTimeline.minimumSpeed / 2 }
    /// One frame of the original at 30 pictures a second.
    static let holdFrame = 1.0 / 30

    public init(timeline: EditTimeline) {
        var result: [TimelinePiece] = []
        var cursor = 0.0
        let clips = timeline.clips
        // A transition may take at most half of each of the clips it joins.
        var blends: [(at: Double, transition: ClipTransition, overlap: Double)] = []
        for (before, after) in zip(clips, clips.dropFirst()) {
            guard let transition = timeline.transition(at: after.start) else { continue }
            let overlap = min(transition.duration, timeline.editedLength(before) / 2, timeline.editedLength(after) / 2)
            if overlap > 0.03 { blends.append((after.start, transition, overlap)) }
        }
        func blend(at time: Double) -> (at: Double, transition: ClipTransition, overlap: Double)? { blends.first { abs($0.at - time) < 0.001 } }
        for kept in timeline.keptSpans {
            var edges: Set<Double> = [kept.start, kept.end]
            let holds = timeline.freezes.filter { $0.at >= kept.start && $0.at < kept.end - 0.0005 }
            for hold in holds { edges.insert(hold.at) }
            for item in blends where item.at > kept.start && item.at < kept.end { edges.insert(item.at) }
            for segment in timeline.speeds {
                if segment.span.start > kept.start, segment.span.start < kept.end { edges.insert(segment.span.start) }
                if segment.span.end > kept.start, segment.span.end < kept.end { edges.insert(segment.span.end) }
            }
            let sorted = edges.sorted()
            for index in 0..<(sorted.count - 1) {
                let span = TimeSpan(sorted[index], sorted[index + 1])
                guard !span.isEmpty else { continue }
                var entry = blend(at: span.start)
                if entry != nil { cursor -= entry!.overlap }
                if let hold = holds.first(where: { abs($0.at - span.start) < 0.0005 }) {
                    let frame = TimeSpan(span.start, min(span.start + Self.holdFrame, span.end))
                    var piece = TimelinePiece(source: frame, start: cursor, factor: frame.duration / hold.duration)
                    if let found = entry { piece.entry = found.transition; piece.overlap = found.overlap; entry = nil }
                    result.append(piece)
                    cursor = piece.end
                }
                let factor = timeline.speed(at: (span.start + span.end) / 2)
                if entry == nil, blend(at: span.start) == nil, let last = result.last, abs(last.factor - factor) < 0.0005, abs(last.source.end - span.start) < 0.0005 {
                    var joined = TimelinePiece(source: TimeSpan(last.source.start, span.end), start: last.start, factor: factor)
                    joined.entry = last.entry; joined.overlap = last.overlap
                    result[result.count - 1] = joined
                    cursor = joined.end
                } else {
                    var piece = TimelinePiece(source: span, start: cursor, factor: factor)
                    if let found = entry { piece.entry = found.transition; piece.overlap = found.overlap }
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
