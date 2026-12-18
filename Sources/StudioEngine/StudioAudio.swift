import AVFoundation
import Foundation

/// How one of the video's own sound tracks (the Mac's sound, the microphone) is heard.
public struct TrackMix: Codable, Equatable, Sendable {
    public var volume: Double
    public var muted: Bool
    public init(volume: Double = 1, muted: Bool = false) { (self.volume, self.muted) = (volume, muted) }
}

/// A stretch of one sound track played louder or quieter than the rest of it. Times are seconds of the ORIGINAL video, like every edit,
/// so the change stays with its moment when other things are cut or sped up.
public struct VolumeSection: Codable, Equatable, Sendable {
    public var track: Int
    public var span: TimeSpan
    public var volume: Double
    public init(track: Int, span: TimeSpan, volume: Double) { (self.track, self.span, self.volume) = (track, span, volume) }
}

/// The sound of an edited video: how loud each part of its own sound is, and the music or voice-over added to it.
public struct StudioAudio: Codable, Equatable, Sendable {
    public static let maximumVolume = 2.0
    public static let maximumFade = 10.0
    /// The shortest stretch of music worth keeping.
    public static let shortestMusic = 0.2

    /// A music or voice-over file.
    public var musicPath: String?
    public var musicVolume = 1.0
    /// How loud all of the video's own sound is, 0 (silent) to 2.
    public var originalVolume = 1.0
    /// Per sound track of the video, in the file's order. A track not listed is left as it is.
    public var tracks: [TrackMix] = []
    public var sections: [VolumeSection] = []
    /// Seconds the video's own sound takes to come up at the start and die away at the end.
    public var fadeIn = 0.0, fadeOut = 0.0
    /// Where the music begins, in seconds of the EDITED video.
    public var musicStart = 0.0
    /// How far into the music file it begins.
    public var musicOffset = 0.0
    /// How long the music plays; nil plays to the end of the file (or of the video).
    public var musicLength: Double?
    public var musicMuted = false
    public var musicLoops = false
    public var musicFadeIn = 0.0, musicFadeOut = 0.0

    public init(musicPath: String? = nil, musicVolume: Double = 1, originalVolume: Double = 1) {
        self.musicPath = musicPath
        self.musicVolume = Self.clamp(musicVolume)
        self.originalVolume = Self.clamp(originalVolume)
    }

    private enum CodingKeys: String, CodingKey {
        case musicPath, musicVolume, originalVolume, tracks, sections, fadeIn, fadeOut, musicStart, musicOffset, musicLength, musicMuted, musicLoops, musicFadeIn, musicFadeOut
    }

    // Projects saved before a setting existed still load, with that setting untouched.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        musicPath = try c.decodeIfPresent(String.self, forKey: .musicPath)
        musicVolume = try c.decodeIfPresent(Double.self, forKey: .musicVolume) ?? 1
        originalVolume = try c.decodeIfPresent(Double.self, forKey: .originalVolume) ?? 1
        tracks = try c.decodeIfPresent([TrackMix].self, forKey: .tracks) ?? []
        sections = try c.decodeIfPresent([VolumeSection].self, forKey: .sections) ?? []
        fadeIn = try c.decodeIfPresent(Double.self, forKey: .fadeIn) ?? 0
        fadeOut = try c.decodeIfPresent(Double.self, forKey: .fadeOut) ?? 0
        musicStart = try c.decodeIfPresent(Double.self, forKey: .musicStart) ?? 0
        musicOffset = try c.decodeIfPresent(Double.self, forKey: .musicOffset) ?? 0
        musicLength = try c.decodeIfPresent(Double.self, forKey: .musicLength)
        musicMuted = try c.decodeIfPresent(Bool.self, forKey: .musicMuted) ?? false
        musicLoops = try c.decodeIfPresent(Bool.self, forKey: .musicLoops) ?? false
        musicFadeIn = try c.decodeIfPresent(Double.self, forKey: .musicFadeIn) ?? 0
        musicFadeOut = try c.decodeIfPresent(Double.self, forKey: .musicFadeOut) ?? 0
    }

    public static func clamp(_ volume: Double) -> Double { min(max(volume, 0), maximumVolume) }

    /// Nothing is changed about the sound.
    public var isDefault: Bool {
        musicPath == nil && abs(originalVolume - 1) < 0.001 && tracks.allSatisfy { $0 == TrackMix() } && sections.isEmpty && fadeIn <= 0 && fadeOut <= 0
    }
    public var musicURL: URL? { musicPath.map { URL(fileURLWithPath: $0) } }

    public func mix(ofTrack index: Int) -> TrackMix { index >= 0 && index < tracks.count ? tracks[index] : TrackMix() }

    public mutating func setMix(_ mix: TrackMix, ofTrack index: Int) {
        guard index >= 0, index < 8 else { return }
        while tracks.count <= index { tracks.append(TrackMix()) }
        tracks[index] = TrackMix(volume: Self.clamp(mix.volume), muted: mix.muted)
        while tracks.last == TrackMix() { tracks.removeLast() }
    }

    /// How much louder or quieter `time` of the original is on this track, from the sections.
    public func sectionVolume(track: Int, at time: Double) -> Double {
        sections.last { $0.track == track && $0.span.start <= time && time < $0.span.end }?.volume ?? 1
    }

    /// Sets one stretch of one track, replacing what was set there. 1 returns it to normal.
    public mutating func setSectionVolume(_ volume: Double, track: Int, over span: TimeSpan) {
        guard !span.isEmpty else { return }
        var next: [VolumeSection] = []
        for section in sections {
            guard section.track == track, section.span.overlap(span) != nil else { next.append(section); continue }
            if span.start - section.span.start > 0.001 { next.append(VolumeSection(track: track, span: TimeSpan(section.span.start, span.start), volume: section.volume)) }
            if section.span.end - span.end > 0.001 { next.append(VolumeSection(track: track, span: TimeSpan(span.end, section.span.end), volume: section.volume)) }
        }
        let volume = Self.clamp(volume)
        if abs(volume - 1) > 0.001 { next.append(VolumeSection(track: track, span: span, volume: volume)) }
        sections = next.sorted { ($0.track, $0.span.start) < ($1.track, $1.span.start) }
    }

    /// Where the music sits in a video `duration` seconds long, given a file `file` seconds long. Nil when none of it would be heard.
    public func musicSpan(videoDuration duration: Double, fileDuration file: Double) -> TimeSpan? {
        let start = max(0, musicStart)
        let available = musicLoops ? .greatestFiniteMagnitude : max(0, file - musicOffset)
        let end = min(duration, start + min(available, musicLength ?? .greatestFiniteMagnitude))
        return end - start > 0.05 ? TimeSpan(start, end) : nil
    }

    // MARK: Loudness over time

    /// One straight change of loudness, in seconds of the edited video.
    public struct Ramp: Equatable, Sendable {
        public var span: TimeSpan
        public var from: Double, to: Double
    }

    /// A fade at each end of `span`, 0 to 1. The two never overlap: each takes at most half.
    private static func fade(at time: Double, in span: TimeSpan, fadeIn: Double, fadeOut: Double) -> Double {
        var value = 1.0
        let up = min(fadeIn, span.duration / 2), down = min(fadeOut, span.duration / 2)
        if up > 0, time < span.start + up { value = max(0, (time - span.start) / up) }
        if down > 0, time > span.end - down { value = max(0, (span.end - time) / down) }
        return value
    }

    private static func ramps(over span: TimeSpan, edges: [Double], fadeIn: Double, fadeOut: Double, level: (Double) -> Double) -> [Ramp] {
        let up = min(fadeIn, span.duration / 2), down = min(fadeOut, span.duration / 2)
        let points = ([span.start, span.end, span.start + up, span.end - down] + edges).filter { $0 >= span.start && $0 <= span.end }.sorted()
        var result: [Ramp] = []
        var last = span.start
        for point in points where point - last > 0.002 {
            let middle = level((last + point) / 2)
            result.append(Ramp(span: TimeSpan(last, point), from: middle * fade(at: last, in: span, fadeIn: up, fadeOut: down),
                               to: middle * fade(at: point, in: span, fadeIn: up, fadeOut: down)))
            last = point
        }
        return result
    }

    /// The loudness of one of the video's own sound tracks along the edited video.
    public func ramps(forTrack track: Int, mapping: TimelineMapping) -> [Ramp] {
        let mix = mix(ofTrack: track)
        let base = mix.muted ? 0 : originalVolume * mix.volume
        // Where each section lands once the cuts and speed changes are made.
        var placed: [(span: TimeSpan, volume: Double)] = []
        for section in sections where section.track == track {
            for piece in mapping.pieces where !TimelineMapping.isHold(piece) {
                guard let part = piece.source.overlap(section.span) else { continue }
                placed.append((TimeSpan(piece.start + (part.start - piece.source.start) / piece.factor, piece.start + (part.end - piece.source.start) / piece.factor), section.volume))
            }
        }
        return Self.ramps(over: TimeSpan(0, mapping.duration), edges: placed.flatMap { [$0.span.start, $0.span.end] }, fadeIn: fadeIn, fadeOut: fadeOut) { time in
            base * (placed.last { $0.span.start <= time && time < $0.span.end }?.volume ?? 1)
        }
    }

    /// The loudness of the music over the stretch where it plays.
    public func musicRamps(over span: TimeSpan) -> [Ramp] {
        let base = musicMuted ? 0 : musicVolume
        return Self.ramps(over: span, edges: [], fadeIn: musicFadeIn, fadeOut: musicFadeOut) { _ in base }
    }

    /// `ramps` for one of the two sets of tracks: coming up over a join into this set, and dying away over a join out of it.
    static func crossfaded(_ ramps: [Ramp], lane: Int, mapping: TimelineMapping) -> [Ramp] {
        var windows: [(span: TimeSpan, rising: Bool)] = []
        var current = 0
        for piece in mapping.pieces where piece.overlap > 0 {
            current = 1 - current
            windows.append((TimeSpan(piece.start, piece.start + piece.overlap), current == lane))
        }
        func gain(_ time: Double, in window: (span: TimeSpan, rising: Bool)) -> Double {
            let p = min(max((time - window.span.start) / window.span.duration, 0), 1)
            return window.rising ? p : 1 - p
        }
        return ramps.flatMap { ramp -> [Ramp] in
            let cuts = ([ramp.span.start, ramp.span.end] + windows.flatMap { [$0.span.start, $0.span.end] })
                .filter { $0 >= ramp.span.start && $0 <= ramp.span.end }.sorted()
            return zip(cuts, cuts.dropFirst()).compactMap { a, b in
                guard b - a > 0.002 else { return nil }
                func level(_ t: Double) -> Double { ramp.from + (ramp.to - ramp.from) * (t - ramp.span.start) / max(ramp.span.duration, 0.001) }
                let window = windows.first { $0.span.start <= (a + b) / 2 && (a + b) / 2 < $0.span.end }
                return Ramp(span: TimeSpan(a, b), from: level(a) * (window.map { gain(a, in: $0) } ?? 1), to: level(b) * (window.map { gain(b, in: $0) } ?? 1))
            }
        }
    }

    /// What has to be rebuilt into the video itself; the rest is loudness, which can change while it plays.
    public var placementKey: [String] { [musicPath ?? "", "\(musicStart)", "\(musicOffset)", "\(musicLength ?? -1)", "\(musicLoops)"] }
}

extension StudioComposition {
    /// Lays the music on its own sound track: from where it was placed, as much of the file as was kept, repeated if it loops.
    static func addMusic(_ audio: StudioAudio, to composition: AVMutableComposition) async throws {
        guard let url = audio.musicURL else { return }
        let music = AVURLAsset(url: url)
        guard let source = try await music.loadTracks(withMediaType: .audio).first else { throw StudioError.failed("That file has no sound that can be used.") }
        let file = try await music.load(.duration).seconds
        guard let span = audio.musicSpan(videoDuration: composition.duration.seconds, fileDuration: file) else { return }
        guard let target = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw StudioError.failed("The music could not be added.")
        }
        var cursor = span.start
        var from = min(max(0, audio.musicOffset), max(0, file - 0.05))
        while span.end - cursor > 0.02 {
            let length = min(file - from, span.end - cursor)
            guard length > 0.02 else { break }
            try target.insertTimeRange(CMTimeRange(start: time(from), duration: time(length)), of: source, at: time(cursor))
            cursor += length
            from = 0                                                       // a repeat starts from the beginning of the file
            if !audio.musicLoops { break }
        }
    }

    /// The loudness of each sound track of `composition`; nil when nothing is changed. The video's own tracks come first, in the file's
    /// order (`sourceTracks` of them), then the music.
    public static func audioMix(for composition: AVAsset, audio: StudioAudio?, mapping: TimelineMapping, sourceTracks: Int) async throws -> AVAudioMix? {
        let blends = mapping.pieces.contains { $0.overlap > 0 }
        guard blends || !(audio?.isDefault ?? true) else { return nil }
        let audio = audio ?? StudioAudio()
        let tracks = try await composition.loadTracks(withMediaType: .audio)
        guard !tracks.isEmpty else { return nil }
        var parameters: [AVMutableAudioMixInputParameters] = []
        // With blended joins the videos' tracks come twice, taking turns, and each set fades across the joins.
        let each = blends ? sourceTracks / 2 : sourceTracks
        for (index, track) in tracks.enumerated() {
            let input = AVMutableAudioMixInputParameters(track: track)
            let ramps: [StudioAudio.Ramp]
            if index < sourceTracks {
                let own = audio.ramps(forTrack: blends ? index % max(each, 1) : index, mapping: mapping)
                ramps = blends ? StudioAudio.crossfaded(own, lane: index / max(each, 1), mapping: mapping) : own
            } else {
                let range = try await track.load(.timeRange)
                let placed = max(0, audio.musicStart)
                ramps = audio.musicRamps(over: TimeSpan(placed, range.end.seconds))
            }
            for ramp in ramps {
                let range = CMTimeRange(start: time(ramp.span.start), end: time(ramp.span.end))
                input.setVolumeRamp(fromStartVolume: Float(ramp.from), toEndVolume: Float(ramp.to), timeRange: range)
            }
            parameters.append(input)
        }
        let mix = AVMutableAudioMix()
        mix.inputParameters = parameters
        return mix
    }
}
