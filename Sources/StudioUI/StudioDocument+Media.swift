import AVFoundation
import Foundation
import StudioEngine
import UniformTypeIdentifiers

/// What a file dropped on the window is used as.
enum StudioFileKind: Equatable {
    case video, picture, sound, captions, unsupported

    init(_ url: URL) {
        let ext = url.pathExtension.lowercased()
        if ["srt", "vtt"].contains(ext) { self = .captions; return }
        guard let type = UTType(filenameExtension: ext) else { self = .unsupported; return }
        if type.conforms(to: .image) { self = .picture }
        else if type.conforms(to: .audio) { self = .sound }
        else if type.conforms(to: .movie) || type.conforms(to: .video) { self = .video }
        else { self = .unsupported }
    }
}

/// Videos and pictures in the edited video: adding, removing and rearranging them. Everything timed (cuts, speeds, zooms, labels,
/// captions, loudness) stays with the clip it was made on. No file is ever written to.
extension StudioDocument {
    /// Whether the video is just the opened file, as it is.
    var isSingleSource: Bool { StudioComposition.isSingleSource(sequence, url: sourceURL, duration: fileDuration) }

    /// What is saved: nothing for a single video.
    var savedClips: [SequenceClip]? { isSingleSource ? nil : sequence.clips }

    /// Files that were moved or deleted since they were added.
    var missingClips: [SequenceClip] {
        var seen: Set<String> = []
        return sequence.clips.filter { $0.isMissing && seen.insert($0.path).inserted }
    }

    // MARK: The recording's own clock

    /// Where a stretch of the opened recording is on the source clock now.
    func sourceSpans(ofRecording span: TimeSpan) -> [TimeSpan] {
        guard !isSingleSource, let path = sourceURL?.standardizedFileURL.path else { return [span] }
        return sequence.spans(ofFile: path, span)
    }

    func sourceTimes(ofRecording time: Double) -> [Double] { sourceSpans(ofRecording: TimeSpan(time, time + 0.002)).map(\.start) }

    /// Where the pointer was at this moment of the source clock, if the moment is part of the recording.
    func pointerPosition(atSource time: Double) -> (x: Double, y: Double)? {
        guard let pointerTrack else { return nil }
        if isSingleSource { return pointerTrack.position(at: time) }
        guard let at = sequence.fileTime(at: time), at.clip.path == sourceURL?.standardizedFileURL.path else { return nil }
        return pointerTrack.position(at: at.seconds)
    }

    // MARK: The picture's size

    /// The size of the finished picture before any background: the first clip's, or the video's own for a single video.
    func canvasSize(of video: AVAssetTrack) async -> CGSize {
        let natural = (try? await video.load(.naturalSize)) ?? videoSize
        if let canvas = sequence.canvas { return canvas.size }
        let opened = sourceURL?.standardizedFileURL.path
        guard !isSingleSource, let first = sequence.clips.first(where: { $0.path == opened && $0.kind == .video }) ?? sequence.clips.first else { return natural }
        if first.kind == .image { return StillClip.size(of: first.url) ?? natural }
        guard let track = try? await AVURLAsset(url: first.url).loadTracks(withMediaType: .video).first,
              let size = try? await track.load(.naturalSize), let transform = try? await track.load(.preferredTransform) else { return natural }
        let shown = CGRect(origin: .zero, size: size).applying(transform)
        return CGSize(width: abs(shown.width), height: abs(shown.height))
    }

    func refreshSize() async {
        guard let video = try? await asset?.loadTracks(withMediaType: .video).first else { return }
        setVideoSize(await canvasSize(of: video))
    }

    /// Reads the sizes, pictures and sound bars again after the clips changed.
    func refreshMedia() async {
        guard let asset else { return }
        if let video = try? await asset.loadTracks(withMediaType: .video).first { setVideoSize(await canvasSize(of: video)) }
        loadThumbnails(asset)
        loadWaveform(asset)
        findReadyMasks()
        makeMissingMasks()
    }

    // MARK: Changing the clips

    /// Changes the clips as one step of undo, moving everything timed along with them. `prepare` may only split clips, which moves
    /// nothing; `change` rearranges.
    @discardableResult
    private func restructure(_ name: String, prepare: (inout StudioSequence) -> Void = { _ in }, change: (inout StudioSequence) -> Void) -> Bool {
        commit(name) { edits in
            var before = edits.sequence
            prepare(&before)
            var after = before
            change(&after)
            guard after != before, !after.isEmpty else { return }
            let remap = SequenceRemap(from: before, to: after)
            edits.timeline = edits.timeline.remapped(remap)
            edits.zoom = edits.zoom.remapped(remap)
            edits.annotations = remap.annotations(edits.annotations)
            edits.captions = remap.captions(edits.captions)
            edits.audio = remap.audio(edits.audio)
            after.looks = remap.looks(edits.sequence.looks)
            after.erases = remap.erases(edits.sequence.erases)
            edits.sequence = after
        }
    }

    /// The position a clip dropped at `time` of the source would take: before or after the clip there, whichever edge is nearer.
    func insertionIndex(at time: Double?) -> Int {
        guard let time, let index = sequence.index(at: time) else { return sequence.clips.count }
        let span = sequence.span(ofClip: index)
        return time < (span.start + span.end) / 2 ? index : index + 1
    }

    /// Takes files dropped or chosen: videos and pictures become clips at `time`, sound becomes the music, subtitle files the captions.
    func add(_ urls: [URL], at time: Double? = nil) {
        guard isLoaded else {
            // With nothing open, the first video is opened and the rest follow it.
            if let first = urls.first(where: { StudioFileKind($0) == .video }) {
                let rest = urls.filter { $0 != first }
                load(url: first)
                if !rest.isEmpty { mediaTask = Task { [weak self] in await self?.loadTask?.value; self?.add(rest) } }
            } else if !urls.isEmpty {
                say("Open a video first, then drop more files to add them.", symbol: "exclamationmark.circle.fill", tone: .warning)
            }
            return
        }
        let previous = mediaTask
        mediaTask = Task { [weak self] in
            await previous?.value
            var clips: [SequenceClip] = [], refused: [String] = []
            for url in urls {
                let path = url.standardizedFileURL.path
                switch StudioFileKind(url) {
                case .picture:
                    if StillClip.size(of: url) != nil { clips.append(SequenceClip(path: path, kind: .image, duration: SequenceClip.pictureSeconds)) }
                    else { refused.append(url.lastPathComponent) }
                case .video:
                    let file = AVURLAsset(url: url)
                    if let length = try? await file.load(.duration).seconds, length.isFinite, length >= 0.1,
                       (try? await file.loadTracks(withMediaType: .video).isEmpty) == false {
                        clips.append(SequenceClip(path: path, duration: length))
                    } else { refused.append(url.lastPathComponent) }
                case .sound: self?.setMusic(url)
                case .captions: self?.importSRT(from: url)
                case .unsupported: refused.append(url.lastPathComponent)
                }
                if Task.isCancelled { return }
            }
            guard let self else { return }
            self.insert(clips, at: time)
            if !refused.isEmpty { self.say("\(refused.joined(separator: ", ")) cannot be used here.", symbol: "exclamationmark.circle.fill", tone: .warning) }
        }
    }

    func insert(_ clips: [SequenceClip], at time: Double? = nil) {
        guard !clips.isEmpty else { return }
        let index = insertionIndex(at: time)
        if restructure(clips.count == 1 ? "Add clip" : "Add \(clips.count) clips", change: { $0.insert(clips, at: index) }) {
            say("Added \(clips.count == 1 ? clips[0].name : "\(clips.count) clips").", symbol: "plus.rectangle.on.rectangle", offersUndo: true)
            seek(toSource: sequence.offsets[min(index, sequence.clips.count - 1)])
        }
    }

    /// Takes a clip out of the video. The file itself stays where it is.
    func removeClip(_ id: UUID) {
        guard sequence.clips.count > 1 else { say("This is the only clip.", symbol: "exclamationmark.circle.fill", tone: .warning); return }
        if restructure("Remove clip", change: { $0.remove(id) }) { say("Clip removed. The file is untouched.", symbol: "trash.fill", offersUndo: true) }
    }

    /// Moves the piece covering `span` so that it starts where `time` of the source is now (the edge of another piece).
    func movePiece(_ span: TimeSpan, to time: Double) {
        guard time < span.start - 0.001 || time > span.end + 0.001 else { return }
        var moving: UUID?
        let done = restructure("Move clip", prepare: { clips in
            clips.split(at: span.start); clips.split(at: span.end); clips.split(at: time)
            moving = clips.index(at: span.start).map { clips.clips[$0].id }
        }, change: { clips in
            guard let moving else { return }
            let target = clips.offsets.firstIndex { $0 >= time - 0.05 } ?? clips.clips.count
            clips.move(moving, to: target)
        })
        if done, let moving, let index = sequence.clips.firstIndex(where: { $0.id == moving }) {
            // The moved clip stays picked, with the playhead on it.
            let start = sequence.offsets[index]
            selectedClip = timeline.clip(at: start + 0.001)
            seek(toSource: start)
            say("Clip moved.", symbol: "arrow.left.arrow.right", offersUndo: true)
        }
    }

    /// Moves the picked clip (or the one under the playhead) one place earlier or later.
    func moveActivePiece(by step: Int) {
        guard let piece = activeClip, let index = timeline.clips.firstIndex(of: piece), timeline.clips.indices.contains(index + step) else { return }
        movePiece(piece, to: step < 0 ? timeline.clips[index + step].start : timeline.clips[index + step].end)
    }

    /// How long a picture clip stays on screen.
    func setPictureDuration(_ seconds: Double, of id: UUID) {
        if restructure("Picture length", change: { $0.setDuration(seconds, of: id) }) {
            say("The picture shows for \(String(format: "%g", seconds)) s.", symbol: "photo", offersUndo: true)
        }
    }

    /// Points clips at a file that was moved.
    func relink(_ path: String, to url: URL) {
        commit("Locate file") { $0.sequence.setPath(url.standardizedFileURL.path, of: path) }
    }
}
