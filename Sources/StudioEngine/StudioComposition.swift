import AVFoundation
import EditorEngine
import Foundation

public enum StudioError: Error, Equatable, LocalizedError {
    case noVideo
    case nothingLeft
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .noVideo: "This file has no video."
        case .nothingLeft: "Everything has been cut out, so there is nothing left to show."
        case .failed(let why): why
        }
    }
}

/// Builds the edited video: the original's pieces, in order, with the sped-up and slowed-down stretches retimed.
/// Nothing is copied: the result points into the original file, so building it is quick and uses no extra disk space.
/// What plays or exports: the edited video, and how its frames are drawn when there is a background around it.
public struct StudioPlayable: @unchecked Sendable {
    public let composition: AVMutableComposition
    public let videoComposition: AVVideoComposition?
    public let audioMix: AVAudioMix?
    public var keepsPitch = true
}

/// Where each clip's picture goes on the finished one, when the video is made of several files (or of a picture).
public struct StudioLayout: Sendable, Equatable {
    public struct Item: Sendable, Equatable {
        /// The clip's stretch of the source clock.
        public var span: TimeSpan
        public var natural: CGSize
        public var transform: CGAffineTransform
        /// When this clip is the screen recording that was opened: the recording's own time at the clip's start. The pointer was recorded
        /// on that clock. Nil for every other clip.
        public var recordingStart: Double? = nil
        /// The picture as it is shown, upright.
        public var display: CGSize {
            let shown = CGRect(origin: .zero, size: natural).applying(transform)
            return CGSize(width: abs(shown.width), height: abs(shown.height))
        }
    }
    public var canvas: CGSize
    public var items: [Item]
    public var looks: [LookSegment] = []
    public var fadeIn = 0.0, fadeOut = 0.0
    /// Seconds of the source clock between one source frame and the next, when slow motion is smoothed.
    public var frameStep: Double? = nil
    /// The composition's track that holds, during slowed stretches, the frame after the one showing.
    public var aheadTrack: CMPersistentTrackID? = nil
    /// Tracks holding ready-made subject masks, one beside each of the videos' tracks; empty when there are none.
    public var maskTracks: [CMPersistentTrackID] = []
    public var carefulMasks = false
    public var erases: [EraseItem] = []
    public var plates: [UUID: PlateFile] = [:]

    public func item(at time: Double) -> Item? { items.first { time < $0.span.end - 0.0005 } ?? items.last }
}

/// The edited video put together, and what drawing it needs to know.
public struct StudioAssembly {
    public let composition: AVMutableComposition
    /// Nil for a single video used as it is.
    public let layout: StudioLayout?
    /// How many of the composition's sound tracks are the videos' own (any music comes after them).
    public let sourceAudioTracks: Int
    /// 2 when clips blend into each other, else 1.
    public var lanes = 1
    public var keepsPitch = true
}

public enum StudioComposition {
    public static func playable(asset: AVAsset, timeline: EditTimeline, framing: BeautifyStyle?, pointer: PointerSetup? = nil, zoom: ZoomTrack? = nil,
                                webcam: WebcamSetup? = nil, annotations: [StudioAnnotation] = [], audio: StudioAudio? = nil, sequence: StudioSequence? = nil) async throws -> StudioPlayable {
        let built = try await assemble(asset: asset, timeline: timeline, webcam: webcam, audio: audio, sequence: sequence)
        return StudioPlayable(composition: built.composition,
                              videoComposition: try await StudioFraming.videoComposition(for: built.composition, style: framing, pointer: pointer, zoom: zoom, webcam: webcam, annotations: annotations, mapping: timeline.mapping, layout: built.layout),
                              audioMix: try await audioMix(for: built.composition, audio: audio, mapping: timeline.mapping, sourceTracks: built.sourceAudioTracks),
                              keepsPitch: built.keepsPitch)
    }

    /// A common clock that divides evenly into 24, 25, 30, 50 and 60 frames per second.
    static let timescale: CMTimeScale = 90_000

    static func time(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: timescale) }

    public static func build(asset: AVAsset, timeline: EditTimeline, webcam: WebcamSetup? = nil, audio: StudioAudio? = nil, sequence: StudioSequence? = nil) async throws -> AVMutableComposition {
        try await assemble(asset: asset, timeline: timeline, webcam: webcam, audio: audio, sequence: sequence).composition
    }

    /// One file's tracks, and the stretch of the source clock it fills.
    private struct Media {
        var span: TimeSpan
        var fileStart: Double
        var video: AVAssetTrack
        var audio: [AVAssetTrack]
        var still: Bool
        var natural: CGSize
        var transform: CGAffineTransform
        /// Held so the tracks stay readable.
        var asset: AVAsset
        var isRecording = false
        /// The file's ready-made subject mask, on the same clock.
        var mask: AVAssetTrack? = nil
        var maskAsset: AVAsset? = nil
    }

    /// Whether the clips are just the one video that was opened, whole and as it is.
    public static func isSingleSource(_ sequence: StudioSequence?, url: URL?, duration: Double) -> Bool {
        guard let sequence else { return true }
        guard sequence.clips.count == 1, let clip = sequence.clips.first, let url else { return false }
        return clip.kind == .video && clip.path == url.standardizedFileURL.path && clip.start < 0.001 && abs(clip.duration - duration) < 0.05
    }

    private static func load(_ asset: AVAsset, span: TimeSpan, fileStart: Double, still: Bool) async throws -> Media {
        guard let video = try await asset.loadTracks(withMediaType: .video).first else { throw StudioError.noVideo }
        return Media(span: span, fileStart: fileStart, video: video, audio: still ? [] : try await asset.loadTracks(withMediaType: .audio), still: still,
                     natural: try await video.load(.naturalSize), transform: try await video.load(.preferredTransform), asset: asset)
    }

    private static func attachMask(to media: inout Media, path: String, in sequence: StudioSequence) async throws {
        guard sequence.looks.contains(where: { $0.look.cutout?.subject == .anything }), let file = sequence.masks[path] else { return }
        let asset = AVURLAsset(url: URL(fileURLWithPath: file))
        media.mask = try? await asset.loadTracks(withMediaType: .video).first
        media.maskAsset = asset
    }

    private static func media(of sequence: StudioSequence, recording: URL?) async throws -> [Media] {
        var result: [Media] = []
        var assets: [String: AVURLAsset] = [:]
        for (index, clip) in sequence.clips.enumerated() {
            let span = sequence.span(ofClip: index)
            var still = clip.kind == .image
            let url: URL
            if clip.isMissing { url = try await StillClip.black(); still = true }          // the video still plays; the gap is black
            else if still { url = try await StillClip.video(for: clip.url) }
            else { url = clip.url }
            let asset = assets[url.path] ?? AVURLAsset(url: url)
            assets[url.path] = asset
            var media = try await load(asset, span: span, fileStart: still ? 0 : clip.start, still: still)
            media.isRecording = !still && clip.path == recording?.standardizedFileURL.path
            if !clip.isMissing { try await attachMask(to: &media, path: clip.path, in: sequence) }
            result.append(media)
        }
        return result
    }

    public static func assemble(asset: AVAsset, timeline: EditTimeline, webcam: WebcamSetup? = nil, audio: StudioAudio? = nil, sequence: StudioSequence? = nil) async throws -> StudioAssembly {
        let url = (asset as? AVURLAsset)?.url
        let assetLength = sequence == nil ? 0 : try await asset.load(.duration).seconds
        let single = isSingleSource(sequence, url: url, duration: assetLength)
        let list: [Media]
        if single {
            var whole = try await load(asset, span: TimeSpan(0, .greatestFiniteMagnitude), fileStart: 0, still: false)
            whole.isRecording = true
            if let sequence, let path = url?.standardizedFileURL.path { try await attachMask(to: &whole, path: path, in: sequence) }
            list = [whole]
        } else {
            list = try await media(of: sequence ?? StudioSequence(), recording: url)
        }
        guard let first = list.first else { throw StudioError.noVideo }
        let pieces = timeline.mapping.pieces
        guard !pieces.isEmpty else { throw StudioError.nothingLeft }

        let composition = AVMutableComposition()
        func addTrack(_ type: AVMediaType) throws -> AVMutableCompositionTrack {
            guard let track = composition.addMutableTrack(withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                throw StudioError.failed("The edited video could not be prepared.")
            }
            return track
        }
        // Blended joins need both clips at once, so pieces then take turns on two sets of tracks.
        let blended = pieces.contains { $0.overlap > 0 }
        let videoTargets = try (0..<(blended ? 2 : 1)).map { _ in try addTrack(.video) }
        let audioCount = list.map(\.audio.count).max() ?? 0
        let audioTargets = try (0..<(blended ? 2 : 1)).map { _ in try (0..<audioCount).map { _ in try addTrack(.audio) } }
        if single {
            videoTargets.forEach { $0.preferredTransform = first.transform }
            composition.naturalSize = first.natural
        }

        // Smooth slow motion: a second copy of each slowed stretch, one source frame ahead, to blend towards.
        var frameStep: Double?
        if sequence?.smoothSlowMotion == true, pieces.contains(where: { $0.factor < 0.999 && !TimelineMapping.isHold($0) }) {
            let rate = Double(try await first.video.load(.nominalFrameRate))
            frameStep = 1 / min(120, max(10, rate > 0 ? rate : 30))
        }
        let ahead = try frameStep.map { _ in try addTrack(.video) }
        let maskTargets = list.contains { $0.mask != nil } ? try videoTargets.map { _ in try addTrack(.video) } : []

        var cursors = [CMTime.zero, CMTime.zero]
        var lane = 0
        for piece in pieces {
            let hold = TimelineMapping.isHold(piece)
            if piece.overlap > 0 { lane = 1 - lane }
            var cursor = blended ? CMTimeMaximum(cursors[lane], time(piece.start)) : cursors[0]
            for media in list {
                guard let part = piece.source.overlap(media.span) else { continue }
                let retimed = abs(piece.factor - 1) > 0.0005
                let newLength = time(part.duration / piece.factor)
                // A picture is one frame stretched over its time; a video is read where the clip says.
                let from = media.still ? CMTime.zero : time(media.fileStart + part.start - (single ? 0 : media.span.start))
                let length = media.still ? CMTime(value: 1, timescale: CMTimeScale(StillClip.frameRate)) : (retimed ? time(part.duration) : time(part.end) - time(part.start))
                if let ahead, let frameStep, !hold, !media.still, piece.factor < 0.999 {
                    let next = CMTimeAdd(from, time(frameStep)), end = try await media.video.load(.timeRange).end
                    let usable = CMTimeMinimum(length, CMTimeSubtract(end, next))
                    if usable > .zero {
                        let at = CMTimeMaximum(ahead.timeRange.isValid ? ahead.timeRange.end : .zero, cursor)
                        try? ahead.insertTimeRange(CMTimeRange(start: next, duration: usable), of: media.video, at: at)
                        ahead.scaleTimeRange(CMTimeRange(start: at, duration: usable), toDuration: CMTimeMultiplyByFloat64(usable, multiplier: 1 / piece.factor))
                    }
                }
                var sources: [(AVAssetTrack, AVMutableCompositionTrack)] = [(media.video, videoTargets[lane])]
                if let mask = media.mask, maskTargets.indices.contains(lane) {
                    // The mask video is on the file's own clock, so it is cut and retimed exactly like the picture.
                    let usable = CMTimeMinimum(length, CMTimeSubtract(try await mask.load(.timeRange).end, from))
                    let target = maskTargets[lane]
                    if usable > .zero {
                        try? target.insertTimeRange(CMTimeRange(start: from, duration: usable), of: mask, at: cursor)
                        if media.still { target.scaleTimeRange(CMTimeRange(start: cursor, duration: usable), toDuration: newLength) }
                        else if retimed { target.scaleTimeRange(CMTimeRange(start: cursor, duration: usable), toDuration: CMTimeMultiplyByFloat64(usable, multiplier: 1 / piece.factor)) }
                    }
                }
                if !hold { sources += zip(media.audio, audioTargets[lane]).map { ($0, $1) } }          // a held picture is silent
                for (source, target) in sources {
                    do { try target.insertTimeRange(CMTimeRange(start: from, duration: length), of: source, at: cursor) } catch {
                        throw StudioError.failed("The edited video could not be put together: \(error.localizedDescription)")
                    }
                    if retimed || media.still { target.scaleTimeRange(CMTimeRange(start: cursor, duration: length), toDuration: newLength) }
                }
                cursor = CMTimeAdd(cursor, retimed || media.still ? newLength : length)
            }
            cursors[blended ? lane : 0] = cursor
        }
        if let webcam, webcam.draws {
            // The camera belongs to the video it was recorded with, wherever that video's clips now are.
            try await addCamera(webcam, to: composition, pieces: pieces, sequence: single ? nil : sequence, screen: url)
        }
        if let audio { try await addMusic(audio, to: composition) }

        var layout: StudioLayout?
        let plain = sequence?.hasPlainPicture ?? true
        if !single || !plain || blended || ahead != nil {
            var items: [StudioLayout.Item] = []
            for media in list { items.append(StudioLayout.Item(span: media.span, natural: media.natural, transform: media.transform, recordingStart: media.isRecording ? media.fileStart : nil)) }
            // The finished picture keeps the shape of the video that was opened, wherever its clips are moved.
            let own = (list.firstIndex { $0.isRecording }.map { items[$0] } ?? items[0]).display
            let canvas = sequence?.canvas?.size ?? CGSize(width: max(2, Int(own.width) & ~1), height: max(2, Int(own.height) & ~1))
            composition.naturalSize = canvas
            layout = StudioLayout(canvas: canvas, items: items, looks: sequence?.looks ?? [], fadeIn: sequence?.fadeIn ?? 0, fadeOut: sequence?.fadeOut ?? 0,
                                  frameStep: frameStep, aheadTrack: ahead?.trackID, maskTracks: maskTargets.map(\.trackID), carefulMasks: sequence?.carefulMasks ?? false,
                                  erases: sequence?.erases ?? [], plates: sequence?.plates ?? [:])
        }
        return StudioAssembly(composition: composition, layout: layout, sourceAudioTracks: audioCount * (blended ? 2 : 1), lanes: blended ? 2 : 1, keepsPitch: sequence?.keepsPitch ?? true)
    }

    /// Puts the camera on a second video track, cut and retimed exactly like the screen, and lined up by its offset.
    private static func addCamera(_ webcam: WebcamSetup, to composition: AVMutableComposition, pieces: [TimelinePiece], sequence: StudioSequence?, screen: URL?) async throws {
        let camera = AVURLAsset(url: webcam.url)
        guard let source = try await camera.loadTracks(withMediaType: .video).first,
              let target = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { return }
        let length = try await camera.load(.duration).seconds
        // Stretches of the source clock that show the screen recording, and the screen's own time at their start.
        var stretches: [(span: TimeSpan, screenStart: Double)] = [(TimeSpan(0, .greatestFiniteMagnitude), 0)]
        if let sequence, let path = screen?.standardizedFileURL.path {
            stretches = zip(sequence.clips, sequence.offsets).compactMap { clip, offset in
                clip.path == path ? (TimeSpan(offset, offset + clip.duration), clip.start) : nil
            }
        }
        for (index, piece) in pieces.enumerated() {
            // Where pieces blend, the camera changes over at the start of the incoming one.
            let limit = index + 1 < pieces.count ? pieces[index + 1].start : .greatestFiniteMagnitude
            for stretch in stretches {
                guard var part = piece.source.overlap(stretch.span) else { continue }
                if piece.end > limit { guard let kept = part.overlap(TimeSpan(piece.source.start, piece.source.start + (limit - piece.start) * piece.factor)) else { continue }; part = kept }
                let shift = stretch.screenStart - stretch.span.start - webcam.offset                    // source clock to the camera's own time
                let wanted = TimeSpan(part.start + shift, part.end + shift)
                guard let have = wanted.overlap(TimeSpan(0, length)), have.duration > 0.01 else { continue }
                let retimed = abs(piece.factor - 1) > 0.0005
                let at = time(piece.start + (part.start - piece.source.start + have.start - wanted.start) / piece.factor)
                do { try target.insertTimeRange(CMTimeRange(start: time(have.start), duration: time(have.duration)), of: source, at: at) } catch { continue }
                if retimed { target.scaleTimeRange(CMTimeRange(start: at, duration: time(have.duration)), toDuration: time(have.duration / piece.factor)) }
            }
        }
    }
}
