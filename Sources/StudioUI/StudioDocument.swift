import AVFoundation
import AppKit
import Combine
import EditorEngine
import RecordingEngine
import StudioEngine

/// One video open in a Studio window: what is loaded, the edits and their undo history, playback of the edited result, and exporting.
@MainActor
final class StudioDocument: ObservableObject {
    enum Phase: Equatable { case empty, loading, ready, failed(String) }
    enum ExportState: Equatable { case idle, working(Double), done(URL, Int64), failed(String) }

    @Published private(set) var phase = Phase.empty
    @Published private(set) var title = "Studio"
    @Published private(set) var isDemo = false
    @Published private(set) var timeline = EditTimeline(sourceDuration: 0)
    @Published private(set) var mapping = TimelineMapping(timeline: EditTimeline(sourceDuration: 0))
    /// The clip the user picked, as a stretch of the original.
    @Published var selectedClip: TimeSpan?
    /// Where the playhead is, in seconds of the ORIGINAL video.
    @Published private(set) var playhead = 0.0
    @Published private(set) var isPlaying = false
    @Published private(set) var thumbnails: [NSImage] = []
    /// How loud the video is along its length (0...1 bars), for the timeline. Empty without sound.
    @Published private(set) var waveform: [Float] = []
    /// How much of the timeline is shown: 1 is all of it, more is closer. `timelineStart` is the first second in view.
    @Published private(set) var timelineZoom = 1.0
    @Published private(set) var timelineStart = 0.0
    private var waveformTask: Task<Void, Never>?
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    @Published private(set) var exportState = ExportState.idle
    @Published var exportFormat = ExportFormat.mp4
    @Published var exportQuality = StudioQuality.original
    @Published var exportScale = StudioScale.original
    /// Frame rate and width for a GIF. A recording starts with the values chosen in Settings.
    @Published var gifOptions = GIFOptions()
    /// The background, padding, corners, shadow and window bar around the video; nil shows the video as it is.
    @Published private(set) var framing: BeautifyStyle?
    /// Where the pointer went while recording, when it was kept apart from the picture. Studio draws it.
    @Published private(set) var pointerTrack: PointerTrack?
    @Published private(set) var pointerStyle = PointerStyle()
    /// Stretches that are magnified, in seconds of the original video.
    @Published private(set) var zoomTrack = ZoomTrack()
    /// How much a new zoom magnifies.
    @Published var zoomScale = 2.0
    /// Labels and boxes shown over the picture for a while.
    @Published private(set) var annotations: [StudioAnnotation] = []
    /// What is said, as lines of text. Drawn on the picture while `showsCaptions` is on; always available as an SRT file.
    @Published private(set) var captions: [Caption] = []
    @Published private(set) var showsCaptions = true
    @Published private(set) var captionMessage: String?
    /// Music added to the video, and how loud each sound is.
    @Published private(set) var audio = StudioAudio()
    @Published private(set) var isTranscribing = false
    private var transcription: Task<Void, Never>?
    /// The camera recorded along with the screen, and how it looks over it.
    @Published private(set) var webcamStyle = WebcamStyle()
    private(set) var webcamFile: URL?
    private var webcamOffset = 0.0
    @Published private(set) var zoomMessage: String?
    /// Set while the edited video is being rebuilt after a timing change.
    @Published private(set) var isUpdating = false
    /// Set when this window holds a fresh recording that is not saved yet.
    private(set) var recording: StudioRecording?
    private var editsForgotten = false
    /// Asks the window to close (after a recording is saved or discarded).
    var closeWindow: () -> Void = {}

    let player = AVPlayer()
    private(set) var sourceURL: URL?
    private var asset: AVURLAsset?
    private(set) var frameRate = 30.0
    private(set) var videoSize = CGSize.zero

    private var undoStack: [EditTimeline] = []
    private var redoStack: [EditTimeline] = []
    private let store: StudioProjectStore
    private let recents: RecentVideos
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var rebuild: Task<Bool, Never>?
    private var thumbnailTask: Task<Void, Never>?
    private var exportTask: Task<Void, Never>?
    private let saver = SaveGate()
    private var loadTask: Task<Void, Never>?
    private var seeking = false
    private var pendingSeek: Double?

    init(store: StudioProjectStore = StudioProjectStore(), recents: RecentVideos? = nil) {
        self.store = store
        self.recents = recents ?? RecentVideos(file: store.directory.appendingPathComponent("recent.json"))
        player.actionAtItemEnd = .pause
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] now in
            MainActor.assumeIsolated { self?.tick(now) }
        }
    }

    // MARK: Loading

    var isLoaded: Bool { phase == .ready }
    var hasEdits: Bool { !timeline.isUnedited || !timeline.splits.isEmpty || framing != nil || !zoomTrack.isEmpty || (hasWebcam && webcamStyle != WebcamStyle()) || !shownLabels.isEmpty || !audio.isDefault || (pointerTrack != nil && pointerStyle != PointerStyle()) }
    /// Everything drawn as text over the picture: the labels, and the captions when they are on.
    var shownLabels: [StudioAnnotation] { annotations + (showsCaptions ? CaptionFiles.labels(captions) : []) }
    var hasWebcam: Bool { webcamFile != nil }
    var webcamSetup: WebcamSetup? { webcamFile.map { WebcamSetup(url: $0, offset: webcamOffset, style: webcamStyle) } }
    var pointerSetup: PointerSetup? { pointerTrack.map { PointerSetup(track: $0, style: pointerStyle) } }

    /// Opens a video file. Any edits saved for it before come back.
    func load(url: URL) {
        loadTask?.cancel()
        loadTask = Task { await open(url: url, demo: false) }
    }

    /// Opens a fresh recording. Studio owns its files until the recording is saved or discarded.
    func load(recording: StudioRecording) {
        self.recording = recording
        exportFormat = recording.format
        gifOptions = recording.gif
        load(url: recording.working)
    }

    /// Draws the built-in demo clip and opens it, so every control can be tried without a recording.
    func loadDemo() {
        loadTask?.cancel()
        loadTask = Task {
            phase = .loading
            do { await open(url: try await DemoClip.ensureCached(), demo: true) } catch { phase = .failed("The demo clip could not be made.") }
        }
    }

    private func open(url: URL, demo: Bool) async {
        phase = .loading
        editsForgotten = false
        resetPlayback()
        let asset = AVURLAsset(url: url)
        do {
            guard try await asset.load(.isPlayable) else { throw StudioError.failed("This file cannot be played.") }
            guard let video = try await asset.loadTracks(withMediaType: .video).first else { throw StudioError.noVideo }
            let length = try await asset.load(.duration).seconds
            guard length.isFinite, length > 0 else { throw StudioError.failed("This video has no length.") }
            try Task.checkCancellation()
            frameRate = max(1, min(120, Double(try await video.load(.nominalFrameRate))))
            videoSize = try await video.load(.naturalSize)
            self.asset = asset
            sourceURL = url
            isDemo = demo
            title = demo ? "Sample clip" : url.deletingPathExtension().lastPathComponent
            undoStack = []; redoStack = []
            publishHistory()
            let saved = demo ? nil : store.project(for: url, duration: length)
            framing = saved?.framing
            pointerStyle = saved?.pointer ?? PointerStyle()
            zoomTrack = saved?.zoom ?? ZoomTrack()
            webcamStyle = saved?.webcam ?? WebcamStyle()
            annotations = saved?.annotations ?? []
            captions = saved?.captions ?? []
            showsCaptions = saved?.showsCaptions ?? true
            audio = saved?.audio ?? StudioAudio()
            captionMessage = nil
            webcamFile = recording?.camera
            webcamOffset = recording?.camera.flatMap { WebcamInfo.read(forCamera: $0)?.offset } ?? 0
            zoomMessage = nil
            pointerTrack = nil
            if let file = recording?.pointer { pointerTrack = await Task.detached { PointerTrack.read(from: file) }.value }
            // Lines drawn on the screen while recording become drawings that fade a few seconds after they were made.
            if saved?.annotations == nil, let track = pointerTrack, !track.strokes.isEmpty {
                annotations = track.strokes.map { StudioAnnotation(kind: .stroke, span: TimeSpan($0.start, min(length, $0.end + 4)), text: "", path: $0.points) }
            }
            // Moments flagged with "zoom here" while recording become zooms, unless the zooms were already edited and saved.
            if saved?.zoom == nil, let track = pointerTrack, track.marks.contains(where: { $0.kind == .zoom }) {
                zoomTrack = ZoomTrack.fromMarks(track, scale: zoomScale, sourceDuration: length)
            }
            setTimeline(saved?.timeline ?? EditTimeline(sourceDuration: length))
            selectedClip = nil
            playhead = 0
            timelineZoom = 1; timelineStart = 0
            // Ready means it can play: the window shows "Opening…" until the edited video is built.
            let playable = await updatePlayer(resumePlaying: false)
            try Task.checkCancellation()
            if playable {
                phase = .ready
                loadThumbnails(asset)
                loadWaveform(asset)
                if !demo, recording == nil { recents.add(url) }          // a recording is remembered once it is saved, not while it is a temporary file
            }
        } catch is CancellationError {
        } catch {
            if Task.isCancelled { return }
            self.asset = nil
            phase = .failed((error as? LocalizedError)?.errorDescription ?? "This video could not be opened.")
        }
    }

    private func resetPlayback() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        isPlaying = false
        thumbnails = []
        thumbnailTask?.cancel()
        rebuild?.cancel()
        exportState = .idle
    }

    /// Lets go of everything: called when the window closes.
    func close() {
        waveformTask?.cancel(); transcription?.cancel(); loadTask?.cancel(); rebuild?.cancel(); thumbnailTask?.cancel(); exportTask?.cancel()
        player.pause()
        player.replaceCurrentItem(with: nil)
        if let endObserver { NotificationCenter.default.removeObserver(endObserver); self.endObserver = nil }
        if let timeObserver { player.removeTimeObserver(timeObserver); self.timeObserver = nil }
        persistNow()
    }

    // MARK: Time

    private func setTimeline(_ new: EditTimeline) {
        timeline = new
        mapping = new.mapping
    }

    /// Length of the edited video.
    var editedDuration: Double { mapping.duration }
    /// The playhead on the edited video's own clock.
    var editedPlayhead: Double { mapping.editedTime(forSource: playhead) }

    private func tick(_ time: CMTime) {
        guard isLoaded, !seeking, player.rate != 0 else { return }
        playhead = mapping.sourceTime(forEdited: max(0, time.seconds))
        keepPlayheadInView()
    }

    // MARK: Playback

    func togglePlay() {
        guard isLoaded, player.currentItem != nil else { return }
        if isPlaying { pause(); return }
        if editedPlayhead >= editedDuration - 0.05 { seek(toSource: mapping.pieces.first?.source.start ?? 0) }
        else if !mapping.isKept(source: playhead) { seek(toSource: playhead) }       // from inside a cut: start where the video resumes
        player.play()
        isPlaying = true
    }

    func pause() {
        player.pause()
        isPlaying = false
    }

    /// How fast the picture is moving now: negative runs backwards.
    var playbackRate: Float { isPlaying ? player.rate : 0 }

    /// J and L: play backwards or forwards, and press again to go faster (1x, 2x, 4x). Pressing the other way slows down and turns round.
    func shuttle(forward: Bool) {
        guard isLoaded, player.currentItem != nil else { return }
        let now = isPlaying ? player.rate : 0
        let next: Float
        if forward { next = now < 0 ? (abs(now) > 1 ? now / 2 : 0) : (now == 0 ? 1 : min(now * 2, 4)) }
        else { next = now > 0 ? (now > 1 ? now / 2 : 0) : (now == 0 ? -1 : max(now * 2, -4)) }
        if next == 0 { pause(); return }
        if next > 0, editedPlayhead >= editedDuration - 0.05 { seek(toSource: mapping.pieces.first?.source.start ?? 0) }
        if next < 0, editedPlayhead <= 0.05 { seek(toSource: mapping.pieces.last?.source.end ?? 0) }
        player.rate = next
        isPlaying = true
    }

    /// Moves to a moment of the original. If that moment was cut out, the picture shown is where the video resumes.
    func seek(toSource time: Double) {
        guard isLoaded else { return }
        let clamped = min(max(0, time), timeline.sourceDuration)
        playhead = clamped
        pendingSeek = mapping.editedTime(forSource: clamped)
        if !seeking { runSeek() }
    }

    private func runSeek() {
        guard let target = pendingSeek else { return }
        pendingSeek = nil
        seeking = true
        player.seek(to: CMTime(seconds: target, preferredTimescale: 90_000), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self else { return }
                self.seeking = false
                if self.pendingSeek != nil { self.runSeek() }
            } }
        }
    }

    /// Steps by whole frames of the original (negative goes back).
    func step(frames: Int) {
        pause()
        seek(toSource: playhead + Double(frames) / frameRate)
    }

    func step(seconds: Double) {
        pause()
        seek(toSource: playhead + seconds)
    }

    // MARK: Editing

    /// Applies one edit as a single undo step. Returns false if it changed nothing.
    @discardableResult
    private func edit(_ change: (inout EditTimeline) -> Void) -> Bool {
        var next = timeline
        change(&next)
        guard next != timeline else { return false }
        undoStack.append(timeline)
        if undoStack.count > 200 { undoStack.removeFirst() }
        redoStack = []
        apply(next)
        return true
    }

    private func apply(_ next: EditTimeline) {
        let timingChanged = next.mapping != mapping
        setTimeline(next)
        if let clip = selectedClip, !next.clips.contains(clip) { selectedClip = next.clip(at: clip.start + 0.001) ?? next.clip(at: playhead) }
        publishHistory()
        if timingChanged { Task { await updatePlayer(resumePlaying: isPlaying) } }
        scheduleSave()
    }

    private func publishHistory() {
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(timeline)
        apply(previous)
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(timeline)
        apply(next)
    }

    /// Cuts the clip under the playhead in two.
    func split() {
        guard isLoaded else { return }
        let at = playhead
        if edit({ $0.split(at: at) }) { selectedClip = timeline.clip(at: at + 0.001) }
    }

    /// Holds the picture at the playhead for a couple of seconds. One undo step.
    func addFreeze(seconds: Double = 2) {
        guard isLoaded else { return }
        let at = playhead
        _ = edit { $0.freeze(at: at, duration: seconds) }
    }

    func removeFreeze(_ id: UUID) { _ = edit { $0.removeFreeze(id) } }
    func setFreezeLength(_ seconds: Double, for id: UUID) { _ = edit { $0.setFreezeLength(seconds, for: id) } }

    /// The held picture the playhead is on, if any.
    var freezeAtPlayhead: Freeze? { timeline.freezes.first { abs($0.at - playhead) < 0.12 } }

    /// Takes the selected clip out, or, if none is selected, the clip under the playhead.
    func deleteSelection() {
        guard isLoaded, let clip = selectedClip ?? timeline.clip(at: playhead) else { return }
        // Never remove the last of the video: say so by doing nothing.
        guard timeline.keptSpans.reduce(0, { $0 + $1.duration }) - clip.duration > EditTimeline.minimumPiece else { return }
        let resumeAt = clip.end
        if edit({ $0.cut(clip) }) {
            selectedClip = nil
            seek(toSource: resumeAt)
        }
    }

    func restoreCut(at time: Double) {
        edit { $0.restore(at: time) }
    }

    /// Plays the selected clip at `factor` times normal speed, or the whole video if no clip is selected.
    func setSpeed(_ factor: Double) {
        guard isLoaded else { return }
        let span = selectedClip ?? timeline.trim
        edit { $0.setSpeed(factor, over: span) }
    }

    /// The speed of the selected clip, or of the video under the playhead.
    var currentSpeed: Double { timeline.speed(at: selectedClip.map { ($0.start + $0.end) / 2 } ?? playhead) }

    func setTrim(start: Double? = nil, end: Double? = nil) {
        edit { $0.setTrim(TimeSpan(start ?? $0.trim.start, end ?? $0.trim.end)) }
    }

    func resetTrim() { edit { $0.setTrim(TimeSpan(0, $0.sourceDuration)) } }

    func resetAllEdits() {
        edit { $0 = EditTimeline(sourceDuration: $0.sourceDuration) }
        selectedClip = nil
        setFraming(nil)
        setPointerStyle(PointerStyle())
        setZoomTrack(ZoomTrack())
        setWebcamStyle(WebcamStyle())
        setAnnotations([])
        setCaptions([])
        setAudio(StudioAudio())
    }

    private func setAnnotations(_ list: [StudioAnnotation]) {
        guard list != annotations else { return }
        annotations = list
        scheduleSave()
        Task { await updatePlayer(resumePlaying: isPlaying) }
    }

    private func setAudio(_ next: StudioAudio) {
        guard next != audio else { return }
        audio = next
        scheduleSave()
        Task { await updatePlayer(resumePlaying: isPlaying) }
    }

    func setMusic(_ url: URL?) { var next = audio; next.musicPath = url?.path; setAudio(next) }
    func setMusicVolume(_ value: Double) { var next = audio; next.musicVolume = min(max(value, 0), 2); setAudio(next) }
    func setOriginalVolume(_ value: Double) { var next = audio; next.originalVolume = min(max(value, 0), 2); setAudio(next) }

    private func setCaptions(_ list: [Caption], shown: Bool? = nil) {
        let shown = shown ?? showsCaptions
        guard list != captions || shown != showsCaptions else { return }
        captions = list; showsCaptions = shown
        scheduleSave()
        Task { await updatePlayer(resumePlaying: isPlaying) }
    }

    func setShowsCaptions(_ on: Bool) { setCaptions(captions, shown: on) }
    func setCaptionText(_ text: String, for id: UUID) {
        setCaptions(captions.map { var c = $0; if c.id == id { c.text = text }; return c })
    }
    func removeCaption(_ id: UUID) { setCaptions(captions.filter { $0.id != id }) }
    func clearCaptions() { captionMessage = nil; setCaptions([]) }

    /// Writes the captions of the edited video as an SRT file.
    func exportSRT(to url: URL) {
        do { try CaptionFiles.srt(captions, mapping: mapping).write(to: url, atomically: true, encoding: .utf8) }
        catch { captionMessage = "The captions could not be saved: \(error.localizedDescription)" }
    }

    func importSRT(from url: URL) {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { captionMessage = "That file could not be read."; return }
        let lines = CaptionFiles.parse(srt: text)
        captionMessage = lines.isEmpty ? "No captions were found in that file." : nil
        if !lines.isEmpty { setCaptions(lines) }
    }

    /// Listens to the video's sound, on this Mac, and writes it down.
    func generateCaptions() {
        guard let url = sourceURL, isLoaded, !isTranscribing else { return }
        isTranscribing = true; captionMessage = nil
        transcription = Task { [weak self] in
            do {
                let lines = try await CaptionTranscriber.transcribe(url)
                self?.setCaptions(lines)
            } catch is CancellationError {
            } catch {
                self?.captionMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            self?.isTranscribing = false
        }
    }

    /// A label or box that shows for a few seconds from the playhead.
    func addAnnotation(_ kind: StudioAnnotation.Kind) {
        let start = min(playhead, max(0, timeline.sourceDuration - 1))
        let item = StudioAnnotation(kind: kind, span: TimeSpan(start, min(timeline.sourceDuration, start + 3)))
        setAnnotations(annotations + [item])
    }

    func updateAnnotation(_ item: StudioAnnotation) {
        guard let index = annotations.firstIndex(where: { $0.id == item.id }) else { return }
        var list = annotations
        list[index] = item
        setAnnotations(list)
    }

    func removeAnnotation(_ id: UUID) { setAnnotations(annotations.filter { $0.id != id }) }

    /// Changes how the camera bubble looks.
    func setWebcamStyle(_ style: WebcamStyle) {
        guard style != webcamStyle, hasWebcam else { return }
        webcamStyle = style
        scheduleSave()
        Task { await updatePlayer(resumePlaying: isPlaying) }
    }

    private func setZoomTrack(_ track: ZoomTrack) {
        guard track != zoomTrack else { return }
        zoomTrack = track
        scheduleSave()
        Task { await updatePlayer(resumePlaying: isPlaying) }
    }

    /// Magnifies the screen around each click that was recorded.
    func autoZoom() {
        guard let pointerTrack, !pointerTrack.clicks.isEmpty else { zoomMessage = "This video has no recorded clicks to follow."; return }
        let made = ZoomTrack.fromClicks(pointerTrack, scale: zoomScale, sourceDuration: timeline.sourceDuration)
        zoomMessage = made.isEmpty ? "The clicks were too close to the start or end to zoom." : nil
        setZoomTrack(made)
    }

    /// A zoom of a few seconds from the playhead, around the pointer if it was recorded, else the middle.
    func addZoomAtPlayhead() {
        let start = min(playhead, max(0, timeline.sourceDuration - ZoomTrack.shortest))
        let end = min(timeline.sourceDuration, start + 2.5)
        guard end - start >= ZoomTrack.shortest else { zoomMessage = "There is no room for a zoom here."; return }
        let at = pointerTrack?.position(at: start) ?? (x: 0.5, y: 0.5)
        var next = zoomTrack
        next.add(ZoomSegment(span: TimeSpan(start, end), x: at.x, y: at.y, scale: zoomScale))
        zoomMessage = nil
        setZoomTrack(next)
    }

    func removeZoom(_ id: UUID) { var next = zoomTrack; next.remove(id); setZoomTrack(next) }
    func clearZooms() { zoomMessage = nil; setZoomTrack(ZoomTrack()) }
    func setZoomScale(_ scale: Double, for id: UUID) { var next = zoomTrack; next.setScale(scale, for: id); setZoomTrack(next) }

    /// Changes how the recorded pointer looks. The picture updates at once.
    func setPointerStyle(_ style: PointerStyle) {
        guard style != pointerStyle, pointerTrack != nil else { return }
        pointerStyle = style
        scheduleSave()
        Task { await updatePlayer(resumePlaying: isPlaying) }
    }

    /// Changes the background around the video. The picture updates at once; the edits are kept as they are.
    func setFraming(_ style: BeautifyStyle?) {
        let style = style.flatMap { $0.isPlain ? nil : $0 }
        guard style != framing else { return }
        framing = style
        scheduleSave()
        Task { await updatePlayer(resumePlaying: isPlaying) }
    }

    // MARK: Player

    /// Rebuilds what plays after a change to the timing. The playhead stays on the same moment of the original.
    /// Returns false only if the edited video could not be built. A rebuild that was replaced by a newer one is not a failure.
    @discardableResult
    private func updatePlayer(resumePlaying: Bool) async -> Bool {
        rebuild?.cancel()
        guard let asset else { return false }
        let timeline = self.timeline, framing = self.framing, pointer = self.pointerSetup, zoom = self.zoomTrack, webcam = self.webcamSetup, notes = self.shownLabels, sound = self.audio
        let anchor = playhead
        let task = Task { [weak self] () -> Bool in
            self?.isUpdating = true
            defer { self?.isUpdating = false }
            do {
                let playable = try await StudioComposition.playable(asset: asset, timeline: timeline, framing: framing, pointer: pointer, zoom: zoom, webcam: webcam, annotations: notes, audio: sound)
                try Task.checkCancellation()
                guard let self else { return false }
                let item = AVPlayerItem(asset: playable.composition)
                item.audioTimePitchAlgorithm = .spectral
                item.videoComposition = playable.videoComposition
                item.audioMix = playable.audioMix
                self.player.replaceCurrentItem(with: item)
                if let endObserver = self.endObserver { NotificationCenter.default.removeObserver(endObserver) }
                self.endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.isPlaying = false }
                }
                self.seeking = false
                self.pendingSeek = nil
                self.playhead = anchor
                self.pendingSeek = timeline.mapping.editedTime(forSource: anchor)
                self.runSeek()
                if resumePlaying { self.player.play(); self.isPlaying = true } else { self.isPlaying = false }
                return true
            } catch StudioError.nothingLeft {
                self?.player.replaceCurrentItem(with: nil)
                self?.isPlaying = false
                return true
            } catch {
                // A newer edit replaced this rebuild (AVFoundation may report that with its own error, not CancellationError): not a failure.
                if Task.isCancelled { return true }
                self?.phase = .failed((error as? LocalizedError)?.errorDescription ?? "The edited video could not be prepared.")
                return false
            }
        }
        rebuild = task
        return await task.value
    }

    // MARK: Thumbnails

    private func loadThumbnails(_ asset: AVURLAsset) {
        thumbnailTask?.cancel()
        let duration = timeline.sourceDuration
        thumbnailTask = Task { [weak self] in
            let count = 36
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 240, height: 135)
            generator.requestedTimeToleranceBefore = CMTime(seconds: duration / Double(count), preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = generator.requestedTimeToleranceBefore
            let times = (0..<count).map { CMTime(seconds: duration * (Double($0) + 0.5) / Double(count), preferredTimescale: 600) }
            var images: [NSImage] = []
            for await result in generator.images(for: times) {
                if Task.isCancelled { return }
                if case .success(_, let image, _) = result { images.append(NSImage(cgImage: image, size: .zero)) }
                if images.count % 6 == 0 || images.count == count { self?.thumbnails = images }
            }
            self?.thumbnails = images
        }
    }

    private func loadWaveform(_ asset: AVURLAsset) {
        waveformTask?.cancel()
        waveform = []
        waveformTask = Task { [weak self] in
            let bars = await Task.detached(priority: .utility) { await Waveform.peaks(of: asset, buckets: 600) }.value
            if !Task.isCancelled { self?.waveform = bars }
        }
    }

    // MARK: Markers

    /// Moments flagged with the marker hotkey while recording, in seconds of the original.
    var markers: [Double] { (pointerTrack?.marks ?? []).filter { $0.kind == .marker }.map(\.time).sorted() }

    /// Jumps to the next (or previous) marker.
    func jumpToMarker(forward: Bool) {
        let all = markers
        guard let target = forward ? all.first(where: { $0 > playhead + 0.05 }) : all.last(where: { $0 < playhead - 0.05 }) else { NSSound.beep(); return }
        seek(toSource: target)
    }

    // MARK: Timeline view

    static let maximumTimelineZoom = 40.0

    /// The part of the video the timeline shows.
    var visibleSpan: TimeSpan {
        let length = timeline.sourceDuration
        guard length > 0 else { return TimeSpan(0, 0) }
        let span = length / timelineZoom
        let start = min(max(0, timelineStart), max(0, length - span))
        return TimeSpan(start, start + span)
    }

    /// Zooms the timeline by `factor` (more than 1 is closer), keeping `anchor` (a moment of the video) where it is on screen.
    func zoomTimeline(by factor: Double, around anchor: Double? = nil) {
        guard isLoaded else { return }
        let before = visibleSpan
        let point = anchor ?? playhead
        let ratio = before.duration > 0 ? (point - before.start) / before.duration : 0.5
        timelineZoom = min(max(timelineZoom * factor, 1), Self.maximumTimelineZoom)
        let span = timeline.sourceDuration / timelineZoom
        timelineStart = min(max(0, point - ratio * span), max(0, timeline.sourceDuration - span))
    }

    func fitTimeline() { timelineZoom = 1; timelineStart = 0 }

    func panTimeline(to start: Double) { timelineStart = min(max(0, start), max(0, timeline.sourceDuration - timeline.sourceDuration / timelineZoom)) }

    /// While playing, a zoomed timeline scrolls to keep the playhead in view.
    private func keepPlayheadInView() {
        guard timelineZoom > 1, isPlaying else { return }
        let view = visibleSpan
        if playhead < view.start || playhead > view.end - view.duration * 0.08 { panTimeline(to: playhead - view.duration * 0.1) }
    }

    // MARK: Saving the edits

    private func scheduleSave() {
        guard !isDemo, !editsForgotten, let url = sourceURL else { return }
        saver.schedule(timeline, framing: framing, pointer: pointerStyle, zoom: zoomTrack, webcam: webcamStyle, annotations: annotations, captions: captions, showsCaptions: showsCaptions, audio: audio, for: url, store: store, after: 0.8)
    }

    private func persistNow() {
        guard !isDemo, !editsForgotten, let url = sourceURL, isLoaded else { return }
        saver.flush(timeline, framing: framing, pointer: pointerStyle, zoom: zoomTrack, webcam: webcamStyle, annotations: annotations, captions: captions, showsCaptions: showsCaptions, audio: audio, for: url, store: store)
    }

    // MARK: Export

    var suggestedFileName: String {
        let base = isDemo ? "Studio demo" : (sourceURL?.deletingPathExtension().lastPathComponent ?? "Video")
        return hasEdits ? "\(base) edited" : base
    }

    var canExport: Bool { isLoaded && mapping.duration > 0 && !isExporting }

    var isExporting: Bool { if case .working = exportState { true } else { false } }

    func export(to destination: URL) {
        guard let asset, canExport else { return }
        let timeline = self.timeline, format = exportFormat, quality = exportQuality, scale = exportScale, source = sourceURL, gif = gifOptions, framing = self.framing, pointer = self.pointerSetup, zoom = self.zoomTrack, webcam = self.webcamSetup, notes = self.shownLabels, sound = self.audio
        exportState = .working(0)
        exportTask = Task { [weak self] in
            do {
                try await StudioExporter.export(asset: asset, sourceURL: source, timeline: timeline, to: destination, format: format, quality: quality, gif: gif, framing: framing, pointer: pointer, zoom: zoom, webcam: webcam, annotations: notes, audio: sound, scale: scale) { value in
                    Task { @MainActor in if self?.isExporting == true { self?.exportState = .working(value) } }
                }
                let bytes = FileSizeText.size(of: destination)
                self?.exportState = .done(destination, bytes)
                self?.recents.add(destination)
                self?.recordingWasSaved(destination, bytes: bytes)
            } catch is CancellationError {
                self?.exportState = .idle
            } catch {
                self?.exportState = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
        }
    }

    func cancelExport() { exportTask?.cancel() }
    func dismissExportResult() { if !isExporting { exportState = .idle } }

    // MARK: A fresh recording

    var isUnsavedRecording: Bool { recording != nil }

    /// What the exported file will weigh, as the file itself (a copy) or an estimate (a re-encode); nil for GIF or before anything is open.
    var estimatedExportBytes: Int64? {
        guard isLoaded, let url = sourceURL else { return nil }
        return StudioExporter.estimatedBytes(sourceBytes: FileSizeText.size(of: url), timeline: timeline, format: exportFormat, quality: exportQuality,
                                             width: Int(videoSize.width), height: Int(videoSize.height), frameRate: frameRate, framing: framing, pointer: pointerSetup, zoom: zoomTrack, webcam: webcamSetup, annotations: shownLabels, audio: audio, scale: exportScale)
    }

    var estimateIsExact: Bool { timeline.isUnedited && !StudioFraming.changesFrames(framing: framing, pointer: pointerSetup, zoom: zoomTrack, webcam: webcamSetup, annotations: shownLabels) && audio.isDefault && exportScale == .original }

    /// The videos opened or saved lately, for the empty window.
    func recentVideos() -> [RecentVideos.Item] { recents.items() }
    func clearRecentVideos() { recents.clear() }

    /// Saves a recording into its folder under its own name, without asking where.
    func saveRecording() {
        guard let recording, canExport else { return }
        try? FileManager.default.createDirectory(at: recording.folder, withIntermediateDirectories: true)      // the first save may need the folder made
        export(to: recording.freeDestination(format: exportFormat))
    }

    /// Deletes the recording and everything made from it.
    func discardRecording() {
        guard let recording else { return }
        exportTask?.cancel()
        removeFiles(of: recording)
        self.recording = nil
        closeWindow()
    }

    /// Keeps the files for the next launch to offer again; the window can close.
    func keepRecordingForLater() { recording = nil }

    private func recordingWasSaved(_ destination: URL, bytes: Int64) {
        guard let recording else { return }
        removeFiles(of: recording)
        self.recording = nil
        recording.onSaved(destination, bytes)
        closeWindow()
    }

    private func removeFiles(of recording: StudioRecording) {
        editsForgotten = true                                          // the file is gone, so its edits must not be written again
        if let url = sourceURL { saver.cancelPending(); store.forget(for: url) }
        player.pause()
        player.replaceCurrentItem(with: nil)
        for file in recording.files { try? FileManager.default.removeItem(at: file) }
    }
}

/// Saves the edits in order. A save that is waiting is dropped the moment a newer one is asked for, and everything runs on one queue,
/// so an older version can never land on disk after a newer one.
final class SaveGate: @unchecked Sendable {
    private let queue = DispatchQueue(label: "capturedeck.studio.save", qos: .utility)
    private let lock = NSLock()
    private var generation = 0

    func schedule(_ timeline: EditTimeline, framing: BeautifyStyle? = nil, pointer: PointerStyle? = nil, zoom: ZoomTrack? = nil, webcam: WebcamStyle? = nil, annotations: [StudioAnnotation] = [], captions: [Caption] = [], showsCaptions: Bool = true, audio: StudioAudio = StudioAudio(), for url: URL, store: StudioProjectStore, after delay: TimeInterval) {
        let mine = lock.withLock { generation += 1; return generation }
        queue.asyncAfter(deadline: .now() + delay) { [self] in
            guard lock.withLock({ generation }) == mine else { return }
            store.save(timeline, framing: framing, pointer: pointer, zoom: zoom, webcam: webcam, annotations: annotations, captions: captions, showsCaptions: showsCaptions, audio: audio, for: url)
        }
    }

    /// Drops any save that is still waiting.
    func cancelPending() { lock.withLock { generation += 1 } }

    /// Saves now, and cancels anything still waiting.
    func flush(_ timeline: EditTimeline, framing: BeautifyStyle? = nil, pointer: PointerStyle? = nil, zoom: ZoomTrack? = nil, webcam: WebcamStyle? = nil, annotations: [StudioAnnotation] = [], captions: [Caption] = [], showsCaptions: Bool = true, audio: StudioAudio = StudioAudio(), for url: URL, store: StudioProjectStore) {
        lock.withLock { generation += 1 }
        queue.sync { store.save(timeline, framing: framing, pointer: pointer, zoom: zoom, webcam: webcam, annotations: annotations, captions: captions, showsCaptions: showsCaptions, audio: audio, for: url) }
    }
}
