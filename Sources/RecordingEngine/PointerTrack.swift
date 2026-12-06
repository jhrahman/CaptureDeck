import AppKit
import CoreGraphics
import Foundation

/// Where the mouse pointer was and when it clicked, saved beside a recording so Studio can draw the pointer itself (bigger, hidden,
/// with click effects) instead of it being fixed into the pixels. Positions are fractions of the recorded picture, measured from its top left.
/// Only the pointer's place and the clicks are kept: never what was typed.
public struct PointerTrack: Codable, Equatable, Sendable {
    public struct Sample: Codable, Equatable, Sendable {
        public var time: Double, x: Double, y: Double
        public init(time: Double, x: Double, y: Double) { (self.time, self.x, self.y) = (time, x, y) }
        public init(from decoder: Decoder) throws {          // stored as [time, x, y]: far smaller than named fields
            var c = try decoder.unkeyedContainer()
            (time, x, y) = (try c.decode(Double.self), try c.decode(Double.self), try c.decode(Double.self))
        }
        public func encode(to encoder: Encoder) throws {
            var c = encoder.unkeyedContainer()
            try c.encode(time); try c.encode(x); try c.encode(y)
        }
    }

    public struct Click: Codable, Equatable, Sendable {
        public var time: Double, x: Double, y: Double
        public init(time: Double, x: Double, y: Double) { (self.time, self.x, self.y) = (time, x, y) }
        public init(from decoder: Decoder) throws {
            var c = try decoder.unkeyedContainer()
            (time, x, y) = (try c.decode(Double.self), try c.decode(Double.self), try c.decode(Double.self))
        }
        public func encode(to encoder: Encoder) throws {
            var c = encoder.unkeyedContainer()
            try c.encode(time); try c.encode(x); try c.encode(y)
        }
    }

    /// A moment the person flagged while recording, with a hotkey: a marker to come back to, or "zoom here".
    public struct Mark: Codable, Equatable, Sendable {
        public enum Kind: String, Codable, Sendable { case marker, zoom }
        public var time: Double, x: Double, y: Double
        public var kind: Kind
        public init(time: Double, x: Double, y: Double, kind: Kind) { (self.time, self.x, self.y, self.kind) = (time, x, y, kind) }
    }

    /// A line drawn on the screen while recording. `points` are fractions of the picture from its top left, flattened as x, y, x, y…
    public struct Stroke: Codable, Equatable, Sendable {
        public var start: Double, end: Double
        public var points: [Double]
        public init(start: Double, end: Double, points: [Double]) { (self.start, self.end, self.points) = (start, end, points) }
    }

    public var duration: Double
    /// In time order.
    public var samples: [Sample]
    public var clicks: [Click]
    public var marks: [Mark]
    public var strokes: [Stroke]

    public init(duration: Double = 0, samples: [Sample] = [], clicks: [Click] = [], marks: [Mark] = [], strokes: [Stroke] = []) {
        self.duration = duration; self.samples = samples; self.clicks = clicks; self.marks = marks; self.strokes = strokes
    }

    private enum CodingKeys: String, CodingKey { case duration, samples, clicks, marks, strokes }

    // Files made before marks existed have none.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        duration = try c.decode(Double.self, forKey: .duration)
        samples = try c.decode([Sample].self, forKey: .samples)
        clicks = try c.decode([Click].self, forKey: .clicks)
        marks = try c.decodeIfPresent([Mark].self, forKey: .marks) ?? []
        strokes = try c.decodeIfPresent([Stroke].self, forKey: .strokes) ?? []
    }

    public var isEmpty: Bool { samples.isEmpty }

    /// Where the pointer was at `time`: between two samples it is on the line between them; before the first and after the last, where it was then.
    public func position(at time: Double) -> (x: Double, y: Double)? {
        guard let first = samples.first, let last = samples.last else { return nil }
        if time <= first.time { return (first.x, first.y) }
        if time >= last.time { return (last.x, last.y) }
        var low = 0, high = samples.count - 1                    // the last sample at or before `time`
        while high - low > 1 {
            let mid = (low + high) / 2
            if samples[mid].time <= time { low = mid } else { high = mid }
        }
        let a = samples[low], b = samples[high]
        let span = b.time - a.time
        guard span > 0 else { return (a.x, a.y) }
        let k = (time - a.time) / span
        return (a.x + (b.x - a.x) * k, a.y + (b.y - a.y) * k)
    }

    /// The clicks that happened in the `window` seconds up to `time`, newest last.
    public func clicks(before time: Double, within window: Double) -> [Click] {
        clicks.filter { $0.time <= time && time - $0.time < window }
    }

    // MARK: Files

    public func write(to url: URL) throws { try JSONEncoder().encode(self).write(to: url, options: .atomic) }
    public static func read(from url: URL) -> PointerTrack? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(PointerTrack.self, from: $0) }
    }

    /// Where the track for a recording is kept: right beside it.
    public static func file(for movie: URL) -> URL { movie.deletingPathExtension().appendingPathExtension("pointer.json") }
}

/// Watches the mouse while a recording runs: sixty times a second it reads where the pointer is and whether a button is down, and keeps a
/// reading only when something changed. It needs no permission, runs only between `start` and `stop`, and costs a fraction of a percent.
public final class PointerRecorder: @unchecked Sendable {
    private let area: @Sendable () -> CGRect
    private let clock: @Sendable () -> Double
    private let queue = DispatchQueue(label: "capturedeck.recording.pointer", qos: .utility)
    private let lock = NSLock()
    private var samples: [PointerTrack.Sample] = []
    private var clicks: [PointerTrack.Click] = []
    private var marks: [PointerTrack.Mark] = []
    private var strokes: [PointerTrack.Stroke] = []
    private var pausedAt: Double?
    private var pausedTotal = 0.0
    private var origin = 0.0
    private var buttonWasDown = false
    private var timer: DispatchSourceTimer?

    /// - Parameters:
    ///   - area: the recorded picture in global coordinates (origin top left), asked for at each reading so a followed window can move.
    ///   - clock: seconds, any steady clock.
    public init(area: @escaping @Sendable () -> CGRect, clock: @escaping @Sendable () -> Double) {
        self.area = area
        self.clock = clock
    }

    public func start() {
        origin = clock()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(16), leeway: .milliseconds(4))
        timer.setEventHandler { [weak self] in self?.poll() }
        timer.resume()
        self.timer = timer
    }

    public func pause() { lock.withLock { if pausedAt == nil { pausedAt = clock() } } }
    public func resume() { lock.withLock { if let at = pausedAt { pausedTotal += clock() - at; pausedAt = nil } } }

    public func stop(duration: Double) -> PointerTrack {
        timer?.cancel()
        timer = nil
        queue.sync {}                                              // a reading already under way finishes first
        return lock.withLock { PointerTrack(duration: duration, samples: samples, clicks: clicks, marks: marks, strokes: strokes) }
    }

    private func poll() {
        guard let location = CGEvent(source: nil)?.location else { return }
        let down = NSEvent.pressedMouseButtons != 0
        ingest(x: location.x, y: location.y, clicked: down && !buttonWasDown)
        buttonWasDown = down
    }

    /// The recording's own clock now (paused time left out), for stamping things drawn live; nil while paused.
    public func recordedTime() -> Double? { lock.withLock { pausedAt == nil ? max(0, clock() - origin - pausedTotal) : nil } }

    /// Keeps a line drawn on the screen. `points` are global screen points (origin top left); `start` and `end` are `recordedTime()` values.
    public func addStroke(globalPoints: [CGPoint], start: Double, end: Double) {
        let rect = area()
        guard rect.width > 0, rect.height > 0, globalPoints.count >= 2 else { return }
        var flat: [Double] = []
        for p in globalPoints { flat += [min(max(Double((p.x - rect.minX) / rect.width), -0.05), 1.05), min(max(Double((p.y - rect.minY) / rect.height), -0.05), 1.05)] }
        lock.withLock { strokes.append(.init(start: start, end: max(end, start + 0.05), points: flat)) }
    }

    /// Flags this moment, at the pointer's place. Ignored while paused.
    public func mark(_ kind: PointerTrack.Mark.Kind) {
        guard let location = CGEvent(source: nil)?.location else { return }
        markAt(x: location.x, y: location.y, kind: kind)
    }

    /// Public so it can be driven without a real mouse.
    public func markAt(x: Double, y: Double, kind: PointerTrack.Mark.Kind) {
        let rect = area()
        guard rect.width > 0, rect.height > 0 else { return }
        let fx = min(max((x - rect.minX) / rect.width, 0), 1), fy = min(max((y - rect.minY) / rect.height, 0), 1)
        lock.withLock {
            guard pausedAt == nil else { return }
            marks.append(.init(time: max(0, clock() - origin - pausedTotal), x: fx, y: fy, kind: kind))
        }
    }

    /// Adds one reading (global point, origin top left). Public so it can be driven without a real mouse.
    public func ingest(x: Double, y: Double, clicked: Bool) {
        let rect = area()
        guard rect.width > 0, rect.height > 0 else { return }
        let fx = min(max((x - rect.minX) / rect.width, -0.05), 1.05), fy = min(max((y - rect.minY) / rect.height, -0.05), 1.05)
        lock.withLock {
            guard pausedAt == nil else { return }
            let time = max(0, clock() - origin - pausedTotal)
            if clicked { clicks.append(.init(time: time, x: fx, y: fy)) }
            if let last = samples.last, !clicked, abs(last.x - fx) < 0.0001, abs(last.y - fy) < 0.0001 { return }
            samples.append(.init(time: time, x: fx, y: fy))
        }
    }
}
