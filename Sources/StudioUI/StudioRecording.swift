import Foundation
import RecordingEngine

/// A fresh recording that Studio owns until it is saved or thrown away: the files made while recording, where the result goes, and what to
/// tell the app when it has been saved. Nothing here runs unless a recording was opened in Studio.
public struct StudioRecording {
    /// The recording as it was made, and any file made from it (the sound-mixed copy). All are deleted once the recording is saved or discarded.
    public let files: [URL]
    /// What Studio opens: the master, or the copy with its sound tracks mixed into one.
    public let working: URL
    /// Where the pointer went while recording (one of `files`), if it was kept apart from the picture.
    public let pointer: URL?
    /// The camera's own video (one of `files`), if the camera was recorded.
    public let camera: URL?
    public let name: String
    public let folder: URL
    public let format: ExportFormat
    public let gif: GIFOptions
    /// "2560 × 1440 · 60 fps · HEVC", and a note when something went wrong while recording.
    public let summary: String
    public let warning: String?
    public let onSaved: @MainActor (URL, Int64) -> Void
    /// The setting "one sound track": the Mac's sound and the microphone are put together when the file is saved.
    public let mixesAudio: Bool

    public init(files: [URL], working: URL, pointer: URL? = nil, camera: URL? = nil, name: String, folder: URL, format: ExportFormat, gif: GIFOptions, summary: String,
                warning: String?, mixesAudio: Bool = false, onSaved: @escaping @MainActor (URL, Int64) -> Void) {
        self.mixesAudio = mixesAudio
        self.files = files; self.working = working; self.pointer = pointer; self.camera = camera; self.name = name; self.folder = folder; self.format = format
        self.gif = gif; self.summary = summary; self.warning = warning; self.onSaved = onSaved
    }

    /// A file name in the folder that replaces nothing: "Name.mp4", "Name 2.mp4", …
    func freeDestination(format: ExportFormat) -> URL {
        let base = name.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/", with: "-")
        let stem = base.isEmpty ? "Recording" : base
        var url = folder.appendingPathComponent("\(stem).\(format.fileExtension)")
        var number = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(stem) \(number).\(format.fileExtension)")
            number += 1
        }
        return url
    }
}
