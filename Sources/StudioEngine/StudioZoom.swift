import CoreGraphics
import Foundation
import RecordingEngine

/// A stretch of the video that is magnified around a point, then eased back out. Times are seconds of the ORIGINAL video, like every edit.
public struct ZoomSegment: Codable, Equatable, Sendable, Identifiable {
    public var id = UUID()
    public var span: TimeSpan
    /// The point to magnify, as fractions of the picture from its top left.
    public var x: Double, y: Double
    /// 1.5 to 4 times.
    public var scale: Double

    public init(span: TimeSpan, x: Double, y: Double, scale: Double = 2) {
        self.span = span
        self.x = min(max(x, 0), 1); self.y = min(max(y, 0), 1)
        self.scale = min(max(scale, 1.2), 4)
    }
}

/// What the picture is showing at one moment: how much it is magnified, and the part of it that is in view.
public struct ZoomView: Equatable, Sendable {
    public var scale: Double
    /// The top-left corner of what is in view, as fractions of the picture (0...1 - 1/scale).
    public var originX: Double, originY: Double
    public static let whole = ZoomView(scale: 1, originX: 0, originY: 0)
    public var isZoomed: Bool { scale > 1.0005 }

    /// Where a point of the picture (fractions from the top left) lands in the magnified view, as fractions of the view.
    public func map(x: Double, y: Double) -> (x: Double, y: Double) { ((x - originX) * scale, (y - originY) * scale) }
}

public struct ZoomTrack: Codable, Equatable, Sendable {
    /// Seconds to ease in and out.
    public static let ramp = 0.4
    public static let shortest = 0.8
    /// Sorted by start, never overlapping.
    public private(set) var segments: [ZoomSegment]

    public init(segments: [ZoomSegment] = []) { self.segments = Self.tidy(segments) }

    public var isEmpty: Bool { segments.isEmpty }

    private static func tidy(_ list: [ZoomSegment]) -> [ZoomSegment] {
        var result: [ZoomSegment] = []
        for item in list.sorted(by: { $0.span.start < $1.span.start }) where item.span.duration >= shortest {
            var item = item
            if let last = result.last, last.span.end > item.span.start {
                if item.span.end - last.span.end < shortest { continue }               // lies inside the one before
                item.span = TimeSpan(last.span.end, item.span.end)
            }
            result.append(item)
        }
        return result
    }

    public mutating func add(_ segment: ZoomSegment) { self = ZoomTrack(segments: segments.filter { $0.span.overlap(segment.span) == nil } + [segment]) }
    public mutating func remove(_ id: UUID) { segments.removeAll { $0.id == id } }
    public mutating func setScale(_ scale: Double, for id: UUID) {
        if let index = segments.firstIndex(where: { $0.id == id }) { segments[index].scale = min(max(scale, 1.2), 4) }
    }

    /// The view at `time`: the whole picture outside the segments, easing in and out at their ends.
    public func view(at time: Double) -> ZoomView {
        guard let segment = segment(at: time) else { return .whole }
        let into = min((time - segment.span.start) / Self.ramp, (segment.span.end - time) / Self.ramp, 1)
        let p = max(0, into)
        let eased = p * p * (3 - 2 * p)
        let scale = 1 + (segment.scale - 1) * eased
        let size = 1 / scale
        return ZoomView(scale: scale, originX: min(max(segment.x - size / 2, 0), 1 - size), originY: min(max(segment.y - size / 2, 0), 1 - size))
    }

    public func remapped(_ remap: SequenceRemap) -> ZoomTrack {
        ZoomTrack(segments: segments.flatMap { segment in
            remap.spans(segment.span).enumerated().map { index, span in
                var copy = segment; copy.span = span; if index > 0 { copy.id = UUID() }; return copy
            }
        })
    }

    public func segment(at time: Double) -> ZoomSegment? { segments.first { $0.span.contains(time) } }

    /// Zooms made from where the recording clicked: in just before a click, out a moment after. Clicks close together in time and place
    /// share one zoom.
    public static func fromClicks(_ track: PointerTrack, scale: Double = 2, sourceDuration: Double) -> ZoomTrack {
        var list: [ZoomSegment] = []
        var lastClick: PointerTrack.Click?
        for click in track.clicks.sorted(by: { $0.time < $1.time }) {
            let start = max(0, click.time - 0.5), end = min(sourceDuration, click.time + 1.8)
            if let previous = lastClick, click.time - previous.time < 1.5, hypot(click.x - previous.x, click.y - previous.y) < 0.25, var last = list.last {
                last.span = TimeSpan(last.span.start, end)
                list[list.count - 1] = last
            } else if end - start >= shortest {
                list.append(ZoomSegment(span: TimeSpan(start, end), x: click.x, y: click.y, scale: scale))
            }
            lastClick = click
        }
        return ZoomTrack(segments: list)
    }

    /// Zooms from the "zoom here" key pressed while recording: a little before the key press (people press it as they begin to look), for a few seconds.
    public static func fromMarks(_ track: PointerTrack, scale: Double = 2, sourceDuration: Double) -> ZoomTrack {
        var list: [ZoomSegment] = []
        for mark in track.marks.filter({ $0.kind == .zoom }).sorted(by: { $0.time < $1.time }) {
            let start = max(0, mark.time - 0.3), end = min(sourceDuration, mark.time + 3)
            if end - start >= shortest { list.append(ZoomSegment(span: TimeSpan(start, end), x: mark.x, y: mark.y, scale: scale)) }
        }
        return ZoomTrack(segments: list)
    }
}
