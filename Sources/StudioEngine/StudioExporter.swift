import AVFoundation
import Foundation
import RecordingEngine

public enum StudioQuality: String, CaseIterable, Sendable {
    /// The best the Mac can make from the original.
    case original
    /// A smaller file, with a little less detail.
    case smaller

    public var title: String { self == .original ? "Original quality" : "Smaller file" }
}

/// Writes the edited video to a file. An unedited video is copied as it is, so it is fast and loses nothing.
public enum StudioExporter {
    /// `progress` is told 0...1 a few times a second.
    public static func export(asset: AVAsset, sourceURL: URL?, timeline: EditTimeline, to destination: URL, format: ExportFormat,
                              quality: StudioQuality, gif: GIFOptions = GIFOptions(), progress: @escaping @Sendable (Double) -> Void) async throws {
        do {
            if format != .gif, timeline.isUnedited, let sourceURL {
                progress(0)
                try await RecordingExporter.movie(sourceURL, to: destination, container: format == .mp4 ? .mp4 : .mov)
                progress(1)
                return
            }
            let composition = try await StudioComposition.build(asset: asset, timeline: timeline)
            if format == .gif {
                try await RecordingExporter.gif(composition, to: destination, options: gif)
                progress(1)
                return
            }
            try await encode(composition, to: destination, container: format == .mp4 ? .mp4 : .mov, quality: quality, progress: progress)
        } catch {
            try? FileManager.default.removeItem(at: destination)           // never leave half a file behind
            throw error
        }
    }

    private static func encode(_ composition: AVAsset, to destination: URL, container: MovieContainer, quality: StudioQuality,
                               progress: @escaping @Sendable (Double) -> Void) async throws {
        let encoder = try await StudioEncoder(composition: composition, to: destination, container: container, quality: quality, progress: progress)
        try await withTaskCancellationHandler { try await encoder.run() } onCancel: { encoder.cancel() }
    }
}
