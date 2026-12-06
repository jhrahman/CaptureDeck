import AVFoundation
import EditorEngine
import Foundation
import RecordingEngine

public enum StudioQuality: String, CaseIterable, Sendable {
    /// The best the Mac can make from the original.
    case original
    /// A smaller file, with a little less detail.
    case smaller

    public var title: String { self == .original ? "Original quality" : "Smaller file" }
}

/// How large the saved video is: the original size, or no taller than a chosen height (never enlarged).
public enum StudioScale: String, CaseIterable, Sendable {
    case original, p1080, p720, p480
    public var title: String {
        switch self { case .original: "Original size"; case .p1080: "1080p"; case .p720: "720p"; case .p480: "480p" }
    }
    public var maxHeight: Double? {
        switch self { case .original: nil; case .p1080: 1080; case .p720: 720; case .p480: 480 }
    }

    /// The saved size for a picture of `size`: even in both directions, as video needs.
    public func apply(to size: CGSize) -> CGSize {
        let factor = maxHeight.map { min(1, $0 / max(size.height, 1)) } ?? 1
        return CGSize(width: max(2, Int((size.width * factor).rounded()) & ~1), height: max(2, Int((size.height * factor).rounded()) & ~1))
    }
}

extension StudioExporter {
    /// About how big the exported file will be, without making it. An unedited video is copied, so its size is exact; an edited one is
    /// re-encoded at a bitrate set by its size and frame rate, so this is an estimate. GIF size cannot be told ahead, so it is nil.
    public static func estimatedBytes(sourceBytes: Int64, timeline: EditTimeline, format: ExportFormat, quality: StudioQuality,
                                      width: Int, height: Int, frameRate: Double, framing: BeautifyStyle? = nil, pointer: PointerSetup? = nil, zoom: ZoomTrack? = nil, webcam: WebcamSetup? = nil, annotations: [StudioAnnotation] = [], audio: StudioAudio? = nil, scale: StudioScale = .original) -> Int64? {
        guard format != .gif else { return nil }
        if timeline.isUnedited, !StudioFraming.changesFrames(framing: framing, pointer: pointer, zoom: zoom, webcam: webcam, annotations: annotations), audio?.isDefault ?? true,
           scale.apply(to: CGSize(width: width, height: height)) == CGSize(width: width & ~1, height: height & ~1) { return sourceBytes }
        let size = StudioFraming.outputSize(forVideo: CGSize(width: width, height: height), style: framing)
        let shown = scale.apply(to: size)
        let (width, height) = (Int(shown.width), Int(shown.height))
        let seconds = TimelineMapping(timeline: timeline).duration
        let video = Double(StudioEncoder.bitrate(width: width, height: height, frameRate: frameRate, quality: quality))
        return Int64((video + 128_000) / 8 * seconds)
    }
}

/// Writes the edited video to a file. An unedited video is copied as it is, so it is fast and loses nothing.
public enum StudioExporter {
    /// `progress` is told 0...1 a few times a second.
    public static func export(asset: AVAsset, sourceURL: URL?, timeline: EditTimeline, to destination: URL, format: ExportFormat,
                              quality: StudioQuality, gif: GIFOptions = GIFOptions(), framing: BeautifyStyle? = nil, pointer: PointerSetup? = nil, zoom: ZoomTrack? = nil, webcam: WebcamSetup? = nil, annotations: [StudioAnnotation] = [], audio: StudioAudio? = nil, scale: StudioScale = .original, progress: @escaping @Sendable (Double) -> Void) async throws {
        do {
            if format != .gif, timeline.isUnedited, !StudioFraming.changesFrames(framing: framing, pointer: pointer, zoom: zoom, webcam: webcam, annotations: annotations), audio?.isDefault ?? true, scale == .original, let sourceURL {
                progress(0)
                try await RecordingExporter.movie(sourceURL, to: destination, container: format == .mp4 ? .mp4 : .mov)
                progress(1)
                return
            }
            let composition = try await StudioComposition.build(asset: asset, timeline: timeline, webcam: webcam, music: audio?.musicURL)
            if format == .gif {
                try await RecordingExporter.gif(composition, to: destination, options: gif, videoComposition: try await StudioFraming.videoComposition(for: composition, style: framing, pointer: pointer, zoom: zoom, webcam: webcam, annotations: annotations, mapping: timeline.mapping))
                progress(1)
                return
            }
            try await encode(composition, to: destination, container: format == .mp4 ? .mp4 : .mov, quality: quality, scale: scale,
                         audioMix: try await StudioComposition.audioMix(for: composition, audio: audio),
                         videoComposition: try await StudioFraming.videoComposition(for: composition, style: framing, pointer: pointer, zoom: zoom, webcam: webcam, annotations: annotations, mapping: timeline.mapping), progress: progress)
        } catch {
            try? FileManager.default.removeItem(at: destination)           // never leave half a file behind
            throw error
        }
    }

    private static func encode(_ composition: AVAsset, to destination: URL, container: MovieContainer, quality: StudioQuality, scale: StudioScale, audioMix: AVAudioMix?, videoComposition: AVVideoComposition?,
                               progress: @escaping @Sendable (Double) -> Void) async throws {
        let encoder = try await StudioEncoder(composition: composition, to: destination, container: container, quality: quality, scale: scale, videoComposition: videoComposition, audioMix: audioMix, progress: progress)
        try await withTaskCancellationHandler { try await encoder.run() } onCancel: { encoder.cancel() }
    }
}
