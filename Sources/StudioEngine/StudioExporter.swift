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

/// How large the saved video is: the original size, or a standard size such as 1080p or 4K. The number is the picture's shorter side, so
/// an upright video chosen as 1080p is 1080 wide. A size larger than the original makes the picture bigger without adding detail.
public enum StudioScale: String, CaseIterable, Sendable {
    case original, p480, p720, p1080, p1440, p2160
    /// The longest side H.264 players can be relied on to take.
    public static let longestSide = 4096.0

    public var title: String {
        switch self { case .original: "Original"; case .p480: "480p"; case .p720: "720p"; case .p1080: "1080p"; case .p1440: "2K"; case .p2160: "4K" }
    }
    public var shortSide: Double? {
        switch self { case .original: nil; case .p480: 480; case .p720: 720; case .p1080: 1080; case .p1440: 1440; case .p2160: 2160 }
    }

    /// The saved size for a picture of `size`: the same shape, even in both directions as video needs.
    public func apply(to size: CGSize) -> CGSize {
        var factor = 1.0
        if let shortSide {
            factor = shortSide / max(min(size.width, size.height), 1)
            factor = min(factor, Self.longestSide / max(size.width, size.height, 1))
        }
        return CGSize(width: max(2, Int((size.width * factor).rounded()) & ~1), height: max(2, Int((size.height * factor).rounded()) & ~1))
    }

    /// Whether this choice makes a picture of `size` bigger than it is.
    public func enlarges(_ size: CGSize) -> Bool { apply(to: size).width > size.width + 1 }
}

extension StudioExporter {
    /// About how big the exported file will be, without making it. An unedited video is copied, so its size is exact; an edited one is
    /// re-encoded at a bitrate set by its size and frame rate, so this is an estimate. GIF size cannot be told ahead, so it is nil.
    public static func estimatedBytes(sourceBytes: Int64, timeline: EditTimeline, format: ExportFormat, quality: StudioQuality,
                                      width: Int, height: Int, frameRate: Double, framing: BeautifyStyle? = nil, pointer: PointerSetup? = nil, zoom: ZoomTrack? = nil, webcam: WebcamSetup? = nil, annotations: [StudioAnnotation] = [], audio: StudioAudio? = nil, scale: StudioScale = .original, sequenced: Bool = false) -> Int64? {
        guard format != .gif else { return nil }
        if !sequenced, timeline.isUnedited, !StudioFraming.changesFrames(framing: framing, pointer: pointer, zoom: zoom, webcam: webcam, annotations: annotations), audio?.isDefault ?? true,
           scale.apply(to: CGSize(width: width, height: height)) == CGSize(width: width & ~1, height: height & ~1) { return sourceBytes }
        let size = StudioFraming.outputSize(forVideo: CGSize(width: width, height: height), style: framing)
        let shown = scale.apply(to: size)
        let (width, height) = (Int(shown.width), Int(shown.height))
        let seconds = TimelineMapping(timeline: timeline).duration
        let video = Double(StudioEncoder.bitrate(width: width, height: height, frameRate: frameRate, quality: quality))
        return Int64((video + 128_000) / 8 * seconds)
    }
}

extension StudioExporter {
    /// The size of the saved MP4 or MOV, measured by really encoding it with these settings. A bitrate alone is far off for screen video,
    /// which is mostly still. A video up to 20 seconds is encoded whole, so the answer is close to exact; a longer one is worked out from
    /// three stretches of it, which is rougher.
    public static func sampledBytes(asset: AVAsset, timeline: EditTimeline, quality: StudioQuality, scale: StudioScale = .original, framing: BeautifyStyle? = nil, pointer: PointerSetup? = nil, zoom: ZoomTrack? = nil, webcam: WebcamSetup? = nil, annotations: [StudioAnnotation] = [], audio: StudioAudio? = nil, sequence: StudioSequence? = nil) async throws -> Int64 {
        let built = try await StudioComposition.assemble(asset: asset, timeline: timeline, webcam: webcam, audio: audio, sequence: sequence)
        let composition = built.composition
        let video = try await StudioFraming.videoComposition(for: composition, style: framing, pointer: pointer, zoom: zoom, webcam: webcam, annotations: annotations, mapping: timeline.mapping, layout: built.layout)
        let mix = try await StudioComposition.audioMix(for: composition, audio: audio, mapping: timeline.mapping, sourceTracks: built.sourceAudioTracks)
        let total = try await composition.load(.duration).seconds
        // Short samples read low (the encoder settles in over a few seconds), so each is several seconds long.
        let length = 6.0
        let stretches: [TimeSpan] = total <= 20 ? [TimeSpan(0, total)]
            : [0.1, 0.45, 0.8].map { let start = min(total * $0, total - length); return TimeSpan(start, start + length) }
        var bytes = 0.0, seconds = 0.0
        for stretch in stretches {
            try Task.checkCancellation()
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("studio-sample-\(UUID().uuidString).mp4")
            defer { try? FileManager.default.removeItem(at: file) }
            let range = CMTimeRange(start: StudioComposition.time(stretch.start), duration: StudioComposition.time(stretch.duration))
            let encoder = try await StudioEncoder(composition: composition, to: file, container: .mp4, quality: quality, scale: scale, videoComposition: video, audioMix: mix, range: range, keepsPitch: built.keepsPitch) { _ in }
            try await withTaskCancellationHandler { try await encoder.run() } onCancel: { encoder.cancel() }
            bytes += Double((try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int64) ?? 0)
            seconds += stretch.duration
        }
        guard seconds > 0, bytes > 0 else { throw StudioError.failed("The size could not be worked out.") }
        return Int64(bytes * total / seconds)
    }
}

extension StudioExporter {
    /// What the GIF of the edited video will weigh, measured from some of its frames drawn as they will be saved.
    public static func sampledGIFBytes(asset: AVAsset, timeline: EditTimeline, gif: GIFOptions, framing: BeautifyStyle? = nil, pointer: PointerSetup? = nil, zoom: ZoomTrack? = nil, webcam: WebcamSetup? = nil, annotations: [StudioAnnotation] = [], sequence: StudioSequence? = nil) async throws -> Int64 {
        let built = try await StudioComposition.assemble(asset: asset, timeline: timeline, webcam: webcam, sequence: sequence)
        let composition = built.composition
        return try await RecordingExporter.gifBytes(composition, options: gif, videoComposition: try await StudioFraming.videoComposition(for: composition, style: framing, pointer: pointer, zoom: zoom, webcam: webcam, annotations: annotations, mapping: timeline.mapping, layout: built.layout))
    }
}

/// Writes the edited video to a file. An unedited video is copied as it is, so it is fast and loses nothing.
public enum StudioExporter {
    /// `progress` is told 0...1 a few times a second.
    public static func export(asset: AVAsset, sourceURL: URL?, timeline: EditTimeline, to destination: URL, format: ExportFormat,
                              quality: StudioQuality, gif: GIFOptions = GIFOptions(), framing: BeautifyStyle? = nil, pointer: PointerSetup? = nil, zoom: ZoomTrack? = nil, webcam: WebcamSetup? = nil, annotations: [StudioAnnotation] = [], audio: StudioAudio? = nil, scale: StudioScale = .original, mixesSoundTracks: Bool = false, sequence: StudioSequence? = nil, progress: @escaping @Sendable (Double) -> Void) async throws {
        do {
            // A chosen size that is already the video's own size needs no redrawing either.
            var sameSize = scale == .original
            if !sameSize, let track = try await asset.loadTracks(withMediaType: .video).first {
                let natural = try await track.load(.naturalSize)
                sameSize = scale.apply(to: natural) == StudioScale.original.apply(to: natural)
            }
            let single = StudioComposition.isSingleSource(sequence, url: sourceURL, duration: try await asset.load(.duration).seconds) && (sequence?.hasPlainPicture ?? true)
            if format != .gif, single, timeline.isUnedited, !StudioFraming.changesFrames(framing: framing, pointer: pointer, zoom: zoom, webcam: webcam, annotations: annotations), audio?.isDefault ?? true, sameSize, let sourceURL {
                progress(0)
                var copied = sourceURL
                let mixed = FileManager.default.temporaryDirectory.appendingPathComponent("studio-mixed-\(UUID().uuidString).mov")
                defer { try? FileManager.default.removeItem(at: mixed) }
                // A recording keeps the Mac's sound and the microphone apart; many players play only the first, so they are put together.
                // The picture is still copied as it is.
                if mixesSoundTracks { copied = try await RecordingExporter.mixingAudio(sourceURL, to: mixed, bitrate: 192_000) }
                try await RecordingExporter.movie(copied, to: destination, container: format == .mp4 ? .mp4 : .mov)
                progress(1)
                return
            }
            var careful = sequence
            careful?.carefulMasks = true
            // Transparency survives only in a MOV; an MP4 shows black there.
            let keepsAlpha = format == .mov && (sequence?.looks.contains { $0.look.cutout?.behind == .transparent } ?? false)
            let built = try await StudioComposition.assemble(asset: asset, timeline: timeline, webcam: webcam, audio: format == .gif ? nil : audio, sequence: careful)
            let composition = built.composition
            if format == .gif {
                try await RecordingExporter.gif(composition, to: destination, options: gif, videoComposition: try await StudioFraming.videoComposition(for: composition, style: framing, pointer: pointer, zoom: zoom, webcam: webcam, annotations: annotations, mapping: timeline.mapping, layout: built.layout))
                progress(1)
                return
            }
            try await encode(composition, to: destination, container: format == .mp4 ? .mp4 : .mov, quality: quality, scale: scale,
                         audioMix: try await StudioComposition.audioMix(for: composition, audio: audio, mapping: timeline.mapping, sourceTracks: built.sourceAudioTracks),
                         videoComposition: try await StudioFraming.videoComposition(for: composition, style: framing, pointer: pointer, zoom: zoom, webcam: webcam, annotations: annotations, mapping: timeline.mapping, layout: built.layout),
                         minimumRate: built.layout == nil ? 1 : 24, keepsPitch: built.keepsPitch, keepsAlpha: keepsAlpha, progress: progress)
        } catch {
            try? FileManager.default.removeItem(at: destination)           // never leave half a file behind
            throw error
        }
    }

    private static func encode(_ composition: AVAsset, to destination: URL, container: MovieContainer, quality: StudioQuality, scale: StudioScale, audioMix: AVAudioMix?, videoComposition: AVVideoComposition?,
                               minimumRate: Double, keepsPitch: Bool, keepsAlpha: Bool, progress: @escaping @Sendable (Double) -> Void) async throws {
        let encoder = try await StudioEncoder(composition: composition, to: destination, container: container, quality: quality, scale: scale, videoComposition: videoComposition, audioMix: audioMix, minimumRate: minimumRate, keepsPitch: keepsPitch, keepsAlpha: keepsAlpha, progress: progress)
        try await withTaskCancellationHandler { try await encoder.run() } onCancel: { encoder.cancel() }
    }
}
