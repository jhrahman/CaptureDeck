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
}

public enum StudioComposition {
    public static func playable(asset: AVAsset, timeline: EditTimeline, framing: BeautifyStyle?, pointer: PointerSetup? = nil, zoom: ZoomTrack? = nil,
                                webcam: WebcamSetup? = nil, annotations: [StudioAnnotation] = [], audio: StudioAudio? = nil) async throws -> StudioPlayable {
        let composition = try await build(asset: asset, timeline: timeline, webcam: webcam, audio: audio)
        let sourceTracks = try await asset.loadTracks(withMediaType: .audio).count
        return StudioPlayable(composition: composition, videoComposition: try await StudioFraming.videoComposition(for: composition, style: framing, pointer: pointer, zoom: zoom, webcam: webcam, annotations: annotations, mapping: timeline.mapping), audioMix: try await audioMix(for: composition, audio: audio, mapping: timeline.mapping, sourceTracks: sourceTracks))
    }

    /// A common clock that divides evenly into 24, 25, 30, 50 and 60 frames per second.
    static let timescale: CMTimeScale = 90_000

    static func time(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: timescale) }

    public static func build(asset: AVAsset, timeline: EditTimeline, webcam: WebcamSetup? = nil, audio: StudioAudio? = nil) async throws -> AVMutableComposition {
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        guard let firstVideo = videoTracks.first else { throw StudioError.noVideo }
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let pieces = timeline.mapping.pieces
        guard !pieces.isEmpty else { throw StudioError.nothingLeft }

        let composition = AVMutableComposition()
        var pairs: [(source: AVAssetTrack, target: AVMutableCompositionTrack)] = []
        for source in [firstVideo] + audioTracks {
            guard let target = composition.addMutableTrack(withMediaType: source.mediaType, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                throw StudioError.failed("The edited video could not be prepared.")
            }
            if source.mediaType == .video { target.preferredTransform = try await source.load(.preferredTransform) }
            pairs.append((source, target))
        }
        composition.naturalSize = try await firstVideo.load(.naturalSize)

        var cursor = CMTime.zero
        for piece in pieces {
            let from = time(piece.source.start), length = time(piece.source.duration)
            let retimed = abs(piece.factor - 1) > 0.0005
            let newLength = retimed ? time(piece.duration) : length
            let hold = TimelineMapping.isHold(piece)
            for (source, target) in pairs {
                if hold, source.mediaType == .audio { continue }                  // a held picture is silent
                do { try target.insertTimeRange(CMTimeRange(start: from, duration: length), of: source, at: cursor) } catch {
                    throw StudioError.failed("The edited video could not be put together: \(error.localizedDescription)")
                }
                if retimed { target.scaleTimeRange(CMTimeRange(start: cursor, duration: length), toDuration: newLength) }
            }
            cursor = CMTimeAdd(cursor, newLength)
        }
        if let webcam, webcam.draws { try await addCamera(webcam, to: composition, pieces: pieces) }
        if let audio { try await addMusic(audio, to: composition) }
        return composition
    }

    /// Puts the camera on a second video track, cut and retimed exactly like the screen, and lined up by its offset.
    private static func addCamera(_ webcam: WebcamSetup, to composition: AVMutableComposition, pieces: [TimelinePiece]) async throws {
        let camera = AVURLAsset(url: webcam.url)
        guard let source = try await camera.loadTracks(withMediaType: .video).first,
              let target = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { return }
        let length = try await camera.load(.duration).seconds
        for piece in pieces {
            let wanted = TimeSpan(piece.source.start - webcam.offset, piece.source.end - webcam.offset)      // in the camera's own time
            guard let have = wanted.overlap(TimeSpan(0, length)), have.duration > 0.01 else { continue }
            let retimed = abs(piece.factor - 1) > 0.0005
            let at = time(piece.start + (have.start - wanted.start) / piece.factor)
            do { try target.insertTimeRange(CMTimeRange(start: time(have.start), duration: time(have.duration)), of: source, at: at) } catch { continue }
            if retimed { target.scaleTimeRange(CMTimeRange(start: at, duration: time(have.duration)), toDuration: time(have.duration / piece.factor)) }
        }
    }
}
