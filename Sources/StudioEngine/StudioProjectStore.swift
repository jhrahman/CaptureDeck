import CryptoKit
import EditorEngine
import Foundation

/// What is remembered about an edited video: the edits, never the video itself. Opening the same file again brings the edits back.
public struct StudioProject: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    public var version = StudioProject.currentVersion
    public var sourcePath: String
    /// A changed length means the file was replaced, so the saved edits no longer fit it.
    public var sourceDuration: Double
    public var timeline: EditTimeline
    /// The background and frame around the video; nil when there is none. Missing in projects saved before it existed.
    public var framing: BeautifyStyle?
    /// How the recorded pointer is drawn; nil means the standard look.
    public var pointer: PointerStyle?
    /// Magnified stretches; nil when there are none.
    public var zoom: ZoomTrack?
    /// How the camera bubble looks; nil means the standard look.
    public var webcam: WebcamStyle?
    /// Labels and boxes; nil when there are none.
    public var annotations: [StudioAnnotation]?
    /// Caption lines (kept even when they are not drawn on the picture), and whether they are drawn; nil means drawn.
    public var captions: [Caption]?
    public var showsCaptions: Bool?
    /// Added music and loudness; nil when the sound is untouched.
    public var audio: StudioAudio?
    /// The clips, when the video is made of more than the one file, or that file was split up and rearranged; nil otherwise.
    public var clips: [SequenceClip]?
    public var canvas: CanvasSpec?
    public var looks: [LookSegment]?
    /// Seconds of fade from black and to black; nil when there is neither.
    public var fades: [Double]?
    public var captionLook: CaptionLook?
    /// Nil means off, and on.
    public var smoothSlowMotion: Bool?
    public var keepsPitch: Bool?
    public var erases: [EraseItem]?
}

public struct StudioProjectStore: Sendable {
    public let directory: URL

    public init(directory: URL = StudioProjectStore.standardDirectory) { self.directory = directory }

    public static var standardDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CaptureDeck", isDirectory: true).appendingPathComponent("Studio", isDirectory: true)
    }

    func url(for source: URL) -> URL {
        let digest = SHA256.hash(data: Data(source.standardizedFileURL.path.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent("\(digest).studio.json")
    }

    /// The saved edits for `source`, if there are some that still fit a video of this length.
    public func load(for source: URL, duration: Double) -> EditTimeline? { project(for: source, duration: duration)?.timeline }

    /// The saved edits and framing for `source`, if they still fit a video of this length.
    public func project(for source: URL, duration: Double) -> StudioProject? {
        guard let data = try? Data(contentsOf: url(for: source)),
              let project = try? JSONDecoder().decode(StudioProject.self, from: data),
              project.version <= StudioProject.currentVersion,
              project.sourcePath == source.standardizedFileURL.path else { return nil }
        if let clips = project.clips {
            // The timing now covers all the clips; what must still hold is that the opened file is as long as the clips taken from it.
            guard clips.allSatisfy({ $0.path != project.sourcePath || $0.start + $0.duration <= duration + 0.05 }),
                  abs(project.sourceDuration - StudioSequence(clips: clips).duration) < 0.05 else { return nil }
        } else if abs(project.sourceDuration - duration) >= 0.05 { return nil }
        return project
    }

    /// A folder for what belongs to `source` besides its edits (cursor data, webcam, captions). Made on first use, removed with the project.
    public func assetsDirectory(for source: URL, create: Bool = true) -> URL {
        let folder = url(for: source).deletingPathExtension().deletingPathExtension().appendingPathExtension("assets")
        if create { try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        return folder
    }

    /// Throws away the edits and assets kept for `source` (its recording was saved or discarded).
    public func forget(for source: URL) {
        try? FileManager.default.removeItem(at: url(for: source))
        try? FileManager.default.removeItem(at: assetsDirectory(for: source, create: false))
    }

    /// Saves the edits, or forgets them when there are none. Safe to call from any thread.
    public func save(_ timeline: EditTimeline, framing: BeautifyStyle? = nil, pointer: PointerStyle? = nil, zoom: ZoomTrack? = nil, webcam: WebcamStyle? = nil, annotations: [StudioAnnotation] = [], captions: [Caption] = [], showsCaptions: Bool = true, audio: StudioAudio = StudioAudio(), clips: [SequenceClip]? = nil, canvas: CanvasSpec? = nil, looks: [LookSegment] = [], fades: [Double] = [0, 0], captionLook: CaptionLook? = nil, smoothSlowMotion: Bool = false, keepsPitch: Bool = true, erases: [EraseItem] = [], for source: URL) {
        let file = url(for: source)
        let framing = framing.flatMap { $0.isPlain ? nil : $0 }
        let pointer = pointer.flatMap { $0 == PointerStyle() ? nil : $0 }
        let zoom = zoom.flatMap { $0.isEmpty ? nil : $0 }
        let webcam = webcam.flatMap { $0 == WebcamStyle() ? nil : $0 }
        let fades = fades.contains { $0 > 0 } ? fades : nil
        let captionLook = captionLook.flatMap { $0 == CaptionLook() ? nil : $0 }
        if erases.isEmpty && !smoothSlowMotion && keepsPitch && captionLook == nil && fades == nil && timeline.isUnedited && timeline.splits.isEmpty && framing == nil && pointer == nil && zoom == nil && webcam == nil && annotations.isEmpty && captions.isEmpty && audio.isDefault && clips == nil && canvas == nil && looks.isEmpty { try? FileManager.default.removeItem(at: file); return }
        let project = StudioProject(sourcePath: source.standardizedFileURL.path, sourceDuration: timeline.sourceDuration, timeline: timeline, framing: framing, pointer: pointer, zoom: zoom, webcam: webcam, annotations: annotations.isEmpty ? nil : annotations,
                                   captions: captions.isEmpty ? nil : captions, showsCaptions: showsCaptions ? nil : false, audio: audio.isDefault ? nil : audio, clips: clips, canvas: canvas, looks: looks.isEmpty ? nil : looks, fades: fades, captionLook: captionLook, smoothSlowMotion: smoothSlowMotion ? true : nil, keepsPitch: keepsPitch ? nil : false, erases: erases.isEmpty ? nil : erases)
        guard let data = try? JSONEncoder().encode(project) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }
}
