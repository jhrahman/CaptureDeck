import CoreGraphics
import Foundation

/// A stretch of one video or picture file used in the edited video. The file is only ever read.
public struct SequenceClip: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable { case video, image }
    public var id: UUID
    public var path: String
    public var kind: Kind
    /// Where in the file the clip begins, in seconds. Always 0 for a picture.
    public var start: Double
    /// How many seconds of the file it covers; for a picture, how long it is shown.
    public var duration: Double

    public static let pictureSeconds = 5.0
    public static let longestPicture = 60.0

    public init(id: UUID = UUID(), path: String, kind: Kind = .video, start: Double = 0, duration: Double) {
        self.id = id
        self.path = path
        self.kind = kind
        self.start = max(0, start)
        self.duration = max(0, duration)
    }

    public var url: URL { URL(fileURLWithPath: path) }
    public var name: String { url.deletingPathExtension().lastPathComponent }
    public var isMissing: Bool { !FileManager.default.fileExists(atPath: path) }
}

/// The clips of an edited video, in order. Laid end to end they make one long "source", and every edit (cut, speed, zoom, label,
/// caption) is kept in that source's seconds, so it works the same whether there is one clip or twenty.
public struct StudioSequence: Codable, Equatable, Sendable {
    public private(set) var clips: [SequenceClip]
    /// The finished picture's size; nil keeps the video's own.
    public var canvas: CanvasSpec?
    /// Crop, turn and placement, by stretch of the source clock.
    public var looks: [LookSegment]

    /// Seconds the picture comes up from black at the start and goes to black at the end.
    public var fadeIn = 0.0, fadeOut = 0.0
    /// Slowed stretches blend from one frame to the next instead of holding each frame.
    public var smoothSlowMotion = false
    /// Voices keep their pitch when sped up or slowed down.
    public var keepsPitch = true
    /// Ready-made subject masks, by the path of the file they belong to. Filled in when playing or exporting, never saved.
    public var masks: [String: String] = [:]
    /// Set for export: people are found more carefully.
    public var carefulMasks = false
    /// Things to take out of the picture, by stretches of the source clock.
    public var erases: [EraseItem] = []
    /// The clean background for erasing "with other moments", by item: the picture file and the part of the frame it covers. Never saved.
    public var plates: [UUID: PlateFile] = [:]

    public init(clips: [SequenceClip] = [], canvas: CanvasSpec? = nil, looks: [LookSegment] = []) {
        self.clips = clips.filter { $0.duration > 0.0005 }
        self.canvas = canvas
        self.looks = looks
    }

    /// Whether the picture is drawn as the files have it.
    public var hasPlainPicture: Bool { canvas == nil && looks.isEmpty && erases.isEmpty && fadeIn <= 0 && fadeOut <= 0 }

    public var duration: Double { clips.reduce(0) { $0 + $1.duration } }
    public var isEmpty: Bool { clips.isEmpty }

    /// Where each clip begins on the source clock.
    public var offsets: [Double] {
        var cursor = 0.0
        return clips.map { clip in defer { cursor += clip.duration }; return cursor }
    }

    /// Where one clip ends and the next begins.
    public var boundaries: [Double] { Array(offsets.dropFirst()) }

    public func span(ofClip index: Int) -> TimeSpan {
        let start = offsets[index]
        return TimeSpan(start, start + clips[index].duration)
    }

    /// The clip holding `time` of the source; the last one holds the very end.
    public func index(at time: Double) -> Int? {
        guard !clips.isEmpty else { return nil }
        var cursor = 0.0
        for (index, clip) in clips.enumerated() {
            cursor += clip.duration
            if time < cursor - 0.0005 { return index }
        }
        return clips.count - 1
    }

    /// The file and the moment in it that `time` of the source shows.
    public func fileTime(at time: Double) -> (clip: SequenceClip, seconds: Double)? {
        guard let index = index(at: time) else { return nil }
        let clip = clips[index]
        return (clip, clip.start + min(max(0, time - offsets[index]), clip.duration))
    }

    /// Where a stretch of a file (in the file's own seconds) appears on the source clock. A file used twice gives two places.
    public func spans(ofFile path: String, _ span: TimeSpan) -> [TimeSpan] {
        zip(clips, offsets).compactMap { clip, offset in
            guard clip.path == path, let part = span.overlap(TimeSpan(clip.start, clip.start + clip.duration)) else { return nil }
            return TimeSpan(offset + part.start - clip.start, offset + part.end - clip.start)
        }
    }

    // MARK: Editing

    /// Divides the clip under `time` in two. Nothing on the source clock moves. Returns false if a piece would be too short.
    @discardableResult
    public mutating func split(at time: Double) -> Bool {
        guard let index = index(at: time) else { return false }
        let into = time - offsets[index]
        let clip = clips[index]
        guard into >= EditTimeline.minimumPiece, clip.duration - into >= EditTimeline.minimumPiece else { return false }
        var left = clip, right = clip
        left.duration = into
        right.id = UUID()
        right.duration = clip.duration - into
        if clip.kind == .video { right.start = clip.start + into }
        clips.replaceSubrange(index...index, with: [left, right])
        return true
    }

    public mutating func insert(_ new: [SequenceClip], at index: Int) { clips.insert(contentsOf: new.filter { $0.duration > 0.0005 }, at: min(max(0, index), clips.count)) }

    public mutating func remove(_ id: UUID) { clips.removeAll { $0.id == id } }

    /// Moves a clip so it sits before the one now at `target` (or at the end).
    public mutating func move(_ id: UUID, to target: Int) {
        guard let from = clips.firstIndex(where: { $0.id == id }) else { return }
        let clip = clips.remove(at: from)
        clips.insert(clip, at: min(max(0, target > from ? target - 1 : target), clips.count))
    }

    public mutating func setDuration(_ duration: Double, of id: UUID) {
        guard let index = clips.firstIndex(where: { $0.id == id }), clips[index].kind == .image else { return }
        clips[index].duration = min(max(duration, EditTimeline.minimumPiece * 5), SequenceClip.longestPicture)
    }

    public mutating func setPath(_ path: String, of old: String) {
        for index in clips.indices where clips[index].path == old { clips[index].path = path }
    }
}

public struct PlateFile: Codable, Equatable, Sendable {
    public var path: String
    public var area: CGRect
    public init(path: String, area: CGRect) { self.path = path; self.area = area }
}

/// Moves everything timed from one arrangement of clips to another: what belonged to a clip goes where the clip goes, and what belonged
/// to a removed clip goes with it.
public struct SequenceRemap: Sendable {
    private let old: StudioSequence
    private let new: StudioSequence
    public init(from old: StudioSequence, to new: StudioSequence) { self.old = old; self.new = new }

    public var newDuration: Double { new.duration }
    public var newBoundaries: [Double] { new.boundaries }

    /// Where a stretch now is: usually one stretch, more when the clips it covered have been moved apart, none when they are gone.
    public func spans(_ span: TimeSpan) -> [TimeSpan] {
        let places = Dictionary(uniqueKeysWithValues: zip(new.clips, new.offsets).map { ($0.0.id, (offset: $0.1, duration: $0.0.duration)) })
        var result: [TimeSpan] = []
        for (clip, offset) in zip(old.clips, old.offsets) {
            guard let part = span.overlap(TimeSpan(offset, offset + clip.duration)), let place = places[clip.id] else { continue }
            let a = place.offset + min(part.start - offset, place.duration)
            var b = place.offset + min(part.end - offset, place.duration)
            // What ran to the end of a clip still does after the clip is made longer.
            if abs(part.end - (offset + clip.duration)) < 0.0005, place.duration > clip.duration { b = place.offset + place.duration }
            if b - a > 0.0005 { result.append(TimeSpan(a, b)) }
        }
        result.sort { $0.start < $1.start }
        return result.reduce(into: []) { joined, span in
            if let last = joined.last, span.start <= last.end + 0.0005 { joined[joined.count - 1].end = max(last.end, span.end) }
            else { joined.append(span) }
        }
    }

    /// Where a moment now is; nil when its clip is gone. A moment on a boundary belongs to the clip that starts there.
    public func point(_ time: Double) -> Double? {
        guard let index = old.index(at: time) else { return nil }
        let id = old.clips[index].id
        guard let target = new.clips.firstIndex(where: { $0.id == id }) else { return nil }
        return new.offsets[target] + min(max(0, time - old.offsets[index]), new.clips[target].duration)
    }
}

extension SequenceRemap {
    public func erases(_ list: [EraseItem]) -> [EraseItem] {
        list.flatMap { item in
            spans(item.span).enumerated().map { index, span in
                var copy = item; copy.span = span
                if index > 0 { copy.id = UUID() }
                let keys = item.keys.compactMap { key in point(key.time).map { EraseKey(time: $0, rect: key.rect) } }.filter { span.contains($0.time) }.sorted { $0.time < $1.time }
                copy.keys = keys.isEmpty ? [EraseKey(time: span.start, rect: item.rect(at: item.span.start))] : keys
                return copy
            }
        }
    }

    public func looks(_ list: [LookSegment]) -> [LookSegment] {
        list.flatMap { segment in spans(segment.span).map { LookSegment(span: $0, look: segment.look) } }.sorted { $0.span.start < $1.span.start }
    }

    public func annotations(_ list: [StudioAnnotation]) -> [StudioAnnotation] {
        list.flatMap { item in
            spans(item.span).enumerated().map { index, span in var copy = item; copy.span = span; if index > 0 { copy.id = UUID() }; return copy }
        }
    }

    public func captions(_ list: [Caption]) -> [Caption] {
        list.flatMap { item in
            spans(item.span).enumerated().map { index, span in var copy = item; copy.span = span; if index > 0 { copy.id = UUID() }; return copy }
        }.sorted { $0.span.start < $1.span.start }
    }

    public func audio(_ audio: StudioAudio) -> StudioAudio {
        var copy = audio
        copy.sections = audio.sections.flatMap { section in spans(section.span).map { VolumeSection(track: section.track, span: $0, volume: section.volume) } }
            .sorted { ($0.track, $0.span.start) < ($1.track, $1.span.start) }
        return copy
    }
}
