import AVFoundation
import AppKit
import Combine
import EditorEngine
import RecordingEngine
import StudioEngine

/// A short message about what an action just did, or why it could not. Shown over the picture for a few seconds.
struct StudioNotice: Equatable {
    enum Tone: Equatable { case done, info, warning }
    let id: Int
    let text: String
    let symbol: String
    let tone: Tone
    let offersUndo: Bool
}

/// Everything the user can change about a video. One of these is one step of undo.
struct StudioEdits: Equatable, Sendable {
    var timeline: EditTimeline
    var framing: BeautifyStyle?
    var pointer: PointerStyle
    var zoom: ZoomTrack
    var webcam: WebcamStyle
    var annotations: [StudioAnnotation]
    var captions: [Caption]
    var showsCaptions: Bool
    var audio: StudioAudio
    var sequence: StudioSequence
    var captionLook: CaptionLook
}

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
    /// How loud each of the video's sound tracks is along its length (0...1 bars), for the timeline. One entry per track; a silent track's is empty.
    @Published private(set) var trackWaveforms: [[Float]] = []
    /// The tracks whose bars have been worked out, so a silent track can be told from one still being read.
    @Published private(set) var readTracks: Set<Int> = []
    /// The first track's bars. Empty without sound.
    var waveform: [Float] { trackWaveforms.first ?? [] }
    /// The music file's bars and length, once read.
    @Published private(set) var musicWaveform: [Float] = []
    @Published private(set) var musicFileDuration = 0.0
    private var musicTask: Task<Void, Never>?
    /// Counts presses on a sound or music lane, so the panel can show the sound controls.
    @Published var soundPicks = 0
    /// The sound track picked together with the clip, by clicking it on its lane; nil means all of the video's sound.
    @Published var selectedTrack: Int?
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
    /// The destination picked in the Export panel.
    @Published var chosenPreset = "Best quality"
    /// The tool whose panel is open on the right.
    @Published var panel = StudioInspector.Tab.edit
    /// The stretch being cropped on the preview, while the crop box is up.
    @Published var cropEditing: TimeSpan?
    /// Whether dragging the crop box keeps its shape.
    @Published var cropKeepsShape = false
    var liveLooks: StudioLiveLooks?
    @Published var isComparing = false
    /// The join between clips picked for a transition, as the source time where the second clip begins.
    @Published var selectedJoin: Double?
    /// Subject masks that are ready, by file path; and how far the one being made is.
    @Published var readyMasks: [String: String] = [:]
    @Published var maskProgress: Double?
    @Published var maskMessage: String?
    var maskTask: Task<Void, Never>?
    var previewTask: Task<Void, Never>?
    /// While on, the preview shows the picked clip whole so boxes can be drawn on it.
    @Published var isErasing = false
    @Published var selectedErase: UUID?
    @Published var readyPlates: [UUID: PlateFile] = [:]
    @Published var eraseProgress: Double?
    @Published var eraseMessage: String?
    var eraseTask: Task<Void, Never>?
    var clipSizes: [String: CGSize] = [:]
    var stageCache: (style: BeautifyStyle, video: CGSize, size: CGSize, inside: CGRect)?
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
    /// How captions are drawn.
    @Published private(set) var captionLook = CaptionLook()
    /// The label, title or picture picked on the preview, the timeline or the panel.
    @Published var selectedLabel: UUID?
    /// The one whose words are being typed on the preview.
    @Published var editingLabel: UUID?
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
    /// What the last action did. Cleared by itself after a few seconds.
    @Published private(set) var notice: StudioNotice?
    private var noticeCount = 0
    private var noticeTask: Task<Void, Never>?
    /// Set when the chosen music file cannot be used (moved, deleted, or no sound in it). The preview plays without it.
    @Published private(set) var musicProblem: String?
    /// True while the pointer is over the timeline, so a two-finger scroll moves along it.
    var pointerOverTimeline = false
    /// Set while the edited video is being rebuilt after a timing change.
    @Published private(set) var isUpdating = false
    /// The clips the video is made of. One clip covering the opened file for an ordinary video.
    @Published private(set) var sequence = StudioSequence()
    /// How long the opened file is.
    private(set) var fileDuration = 0.0
    /// Set when this window holds a fresh recording that is not saved yet.
    private(set) var recording: StudioRecording?
    private var editsForgotten = false
    /// Asks the window to close (after a recording is saved or discarded).
    var closeWindow: () -> Void = {}

    let player = AVPlayer()
    private(set) var sourceURL: URL?
    private(set) var asset: AVURLAsset?
    private(set) var frameRate = 30.0
    private(set) var videoSize = CGSize.zero
    func setVideoSize(_ size: CGSize) { objectWillChange.send(); videoSize = size }

    private var undoStack: [(edits: StudioEdits, name: String)] = []
    private var redoStack: [(edits: StudioEdits, name: String)] = []
    /// The edits as they were when a drag began, so the whole drag is one step of undo.
    private var gesture: (edits: StudioEdits, name: String)?
    /// Every step's name, oldest first, including the ones undone.
    @Published private(set) var historyNames: [String] = []
    /// How many of them are in effect.
    @Published private(set) var historyPosition = 0
    var mediaTask: Task<Void, Never>?
    private let store: StudioProjectStore
    var maskStore: StudioProjectStore { store }
    private let recents: RecentVideos
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var rebuild: Task<Bool, Never>?
    private var thumbnailTask: Task<Void, Never>?
    private var exportTask: Task<Void, Never>?
    private let saver = SaveGate()
    private(set) var loadTask: Task<Void, Never>?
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
    var hasEdits: Bool { (!sequence.isEmpty && (!isSingleSource || !sequence.hasPlainPicture)) || !timeline.isUnedited || !timeline.splits.isEmpty || framing != nil || !zoomTrack.isEmpty || (hasWebcam && webcamStyle != WebcamStyle()) || !shownLabels.isEmpty || !audio.isDefault || (pointerTrack != nil && pointerStyle != PointerStyle()) }
    /// Everything drawn as text over the picture: the labels, and the captions when they are on.
    var shownLabels: [StudioAnnotation] { annotations + (showsCaptions ? CaptionFiles.labels(captions, look: captionLook) : []) }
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
            fileDuration = length
            self.asset = asset
            sourceURL = url
            isDemo = demo
            title = demo ? "Sample clip" : url.deletingPathExtension().lastPathComponent
            undoStack = []; redoStack = []; gesture = nil
            publishHistory()
            let saved = demo ? nil : store.project(for: url, duration: length)
            framing = saved?.framing
            pointerStyle = saved?.pointer ?? PointerStyle()
            zoomTrack = saved?.zoom ?? ZoomTrack()
            webcamStyle = saved?.webcam ?? WebcamStyle()
            annotations = saved?.annotations ?? []
            captions = saved?.captions ?? []
            showsCaptions = saved?.showsCaptions ?? true
            captionLook = saved?.captionLook ?? CaptionLook()
            selectedLabel = nil; editingLabel = nil
            maskTask?.cancel(); maskProgress = nil; maskMessage = nil
            readyMasks = [:]
            audio = saved?.audio ?? StudioAudio()
            sequence = StudioSequence(clips: saved?.clips ?? [SequenceClip(path: url.standardizedFileURL.path, duration: length)],
                                      canvas: saved?.canvas, looks: saved?.looks ?? [])
            sequence.fadeIn = saved?.fades?.first ?? 0
            sequence.fadeOut = saved?.fades?.last ?? 0
            sequence.smoothSlowMotion = saved?.smoothSlowMotion ?? false
            sequence.keepsPitch = saved?.keepsPitch ?? true
            sequence.erases = saved?.erases ?? []
            eraseTask?.cancel(); eraseProgress = nil; eraseMessage = nil; readyPlates = [:]; selectedErase = nil; isErasing = false
            selectedJoin = nil
            cropEditing = nil
            captionMessage = nil
            musicProblem = nil
            dismissNotice()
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
            videoSize = await canvasSize(of: video)
            let soundTracks = try await asset.loadTracks(withMediaType: .audio).count
            trackWaveforms = Array(repeating: [], count: soundTracks)
            loadMusicInfo()
            selectedTrack = nil
            selectedClip = nil
            playhead = 0
            timelineZoom = 1; timelineStart = 0
            findReadyMasks()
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
        trackWaveforms = []
        thumbnails = []
        thumbnailTask?.cancel()
        rebuild?.cancel()
        exportState = .idle
    }

    /// Lets go of everything: called when the window closes.
    func close() {
        noticeTask?.cancel()
        mediaTask?.cancel()
        maskTask?.cancel()
        previewTask?.cancel()
        eraseTask?.cancel()
        musicTask?.cancel(); waveformTask?.cancel(); transcription?.cancel(); loadTask?.cancel(); rebuild?.cancel(); thumbnailTask?.cancel(); exportTask?.cancel()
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

    // MARK: Feedback

    func say(_ text: String, symbol: String = "checkmark.circle.fill", tone: StudioNotice.Tone = .done, offersUndo: Bool = false) {
        noticeCount += 1
        let shown = StudioNotice(id: noticeCount, text: text, symbol: symbol, tone: tone, offersUndo: offersUndo)
        notice = shown
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: tone == .warning ? 5_000_000_000 : 3_000_000_000)
            if !Task.isCancelled, self?.notice?.id == shown.id { self?.notice = nil }
        }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    /// An action that could not be done: says why, so a button never seems dead.
    func refuse(_ why: String) { say(why, symbol: "exclamationmark.circle.fill", tone: .warning) }

    func dismissNotice() { noticeTask?.cancel(); notice = nil }

    // MARK: Editing

    private var edits: StudioEdits {
        StudioEdits(timeline: timeline, framing: framing, pointer: pointerStyle, zoom: zoomTrack, webcam: webcamStyle,
                    annotations: annotations, captions: captions, showsCaptions: showsCaptions, audio: audio, sequence: sequence, captionLook: captionLook)
    }

    /// Applies one change as a single undo step. Returns false if it changed nothing.
    @discardableResult
    func commit(_ name: String, _ change: (inout StudioEdits) -> Void) -> Bool {
        let now = edits
        var next = now
        change(&next)
        guard next != now else { return false }
        if gesture == nil {
            undoStack.append((now, name))
            redoStack = []
        } else {
            gesture?.name = name
        }
        apply(next)
        return true
    }

    /// A drag that changes something many times over is one step: call this when it starts and `endGesture` when it is let go.
    func beginGesture() { if gesture == nil { gesture = (edits, "Change") } }

    func endGesture() {
        guard let start = gesture else { return }
        gesture = nil
        guard start.edits != edits else { return }
        undoStack.append((start.edits, start.name))
        redoStack = []
        publishHistory()
    }

    @discardableResult
    func edit(_ name: String, _ change: (inout EditTimeline) -> Void) -> Bool { commit(name) { change(&$0.timeline) } }

    func apply(_ next: StudioEdits) {
        let before = edits
        let timingChanged = next.timeline.mapping != mapping
        var sameTiming = before
        sameTiming.timeline = next.timeline
        if next.timeline != timeline { setTimeline(next.timeline) }
        if next.framing != framing { framing = next.framing }
        if next.pointer != pointerStyle { pointerStyle = next.pointer }
        if next.zoom != zoomTrack { zoomTrack = next.zoom }
        if next.webcam != webcamStyle { webcamStyle = next.webcam }
        if next.annotations != annotations { annotations = next.annotations }
        if next.captions != captions { captions = next.captions }
        if next.showsCaptions != showsCaptions { showsCaptions = next.showsCaptions }
        if next.captionLook != captionLook { captionLook = next.captionLook }
        let sequenceChanged = next.sequence.clips != sequence.clips
        // A change only to how clips are placed swaps the looks in the frame drawing, with no rebuild.
        var sameLooks = before
        (sameLooks.sequence.looks, sameLooks.sequence.erases) = (next.sequence.looks, next.sequence.erases)
        let looksOnly = sameLooks == next && before != next
        if next.sequence != sequence {
            sequence = next.sequence
            if sequenceChanged {
                selectedClip = nil
                playhead = min(playhead, next.timeline.sourceDuration)
                timelineStart = 0
            } else {
                Task { await refreshSize() }
            }
        }
        let placementChanged = next.audio.placementKey != before.audio.placementKey
        if next.audio != audio {
            let newFile = next.audio.musicPath != audio.musicPath
            audio = next.audio
            if placementChanged { musicProblem = nil }
            if newFile { loadMusicInfo() }
        }
        if let clip = selectedClip, !next.timeline.clips.contains(clip) { selectedClip = next.timeline.clip(at: clip.start + 0.001) ?? next.timeline.clip(at: playhead) }
        publishHistory()
        // A split alone changes nothing about the picture, so the player is left as it is. A change of loudness only swaps the mix,
        // so the picture does not reload and playback carries on.
        var loudnessOnly = sameTiming
        loudnessOnly.audio = next.audio
        // While cropping the preview shows the whole clip, so a new crop box changes nothing in it.
        // Moving or restyling text swaps what is drawn, too.
        var sameText = before
        (sameText.annotations, sameText.captions, sameText.showsCaptions, sameText.captionLook) = (next.annotations, next.captions, next.showsCaptions, next.captionLook)
        let textOnly = sameText == next && before != next
        if textOnly, cropEditing != nil || showLabels() {
        } else if looksOnly, cropEditing != nil || showLooks(next.sequence.looks, erases: next.sequence.erases) {
        } else if !timingChanged, loudnessOnly == next, sameTiming.audio != next.audio, !placementChanged, !isUpdating, player.currentItem != nil {
            Task { await updateMix() }
        } else if timingChanged || sameTiming != next {
            Task { await updatePlayer(resumePlaying: isPlaying) }
        }
        if sequenceChanged { Task { await refreshMedia() } }
        scheduleSave()
    }

    private func publishHistory() {
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
        historyNames = undoStack.map(\.name) + redoStack.reversed().map(\.name)
        historyPosition = undoStack.count
    }

    /// Goes straight to the state after `position` steps (0 is the video as it was opened), undoing or redoing as needed.
    func jumpHistory(to position: Int) {
        endCrop()
        let target = min(max(0, position), undoStack.count + redoStack.count)
        guard target != undoStack.count else { return }
        var current = edits
        while undoStack.count > target, let step = undoStack.popLast() { redoStack.append((current, step.name)); current = step.edits }
        while undoStack.count < target, let step = redoStack.popLast() { undoStack.append((current, step.name)); current = step.edits }
        publishHistory()
        apply(current)
        say(target == 0 ? "Back to the start." : "Back to: \(undoStack[target - 1].name)", symbol: "clock.arrow.circlepath", tone: .info)
    }

    /// What the next undo and redo would take back, for the buttons' tooltips.
    var undoName: String? { undoStack.last?.name }
    var redoName: String? { redoStack.last?.name }

    func undo() {
        endCrop()
        guard let step = undoStack.popLast() else { if isLoaded { refuse("Nothing to undo.") }; return }
        redoStack.append((edits, step.name))
        publishHistory()
        apply(step.edits)
        say("Undid: \(step.name)", symbol: "arrow.uturn.backward.circle.fill", tone: .info)
    }

    func redo() {
        endCrop()
        guard let step = redoStack.popLast() else { if isLoaded { refuse("Nothing to redo.") }; return }
        undoStack.append((edits, step.name))
        publishHistory()
        apply(step.edits)
        say("Redid: \(step.name)", symbol: "arrow.uturn.forward.circle.fill", tone: .info)
    }

    /// The clip that Split, Delete and Speed act on: the picked one, or else the one under the playhead.
    var activeClip: TimeSpan? { selectedClip ?? timeline.clip(at: playhead) }

    /// "Clip 2 of 3" for the active clip.
    var activeClipName: String? {
        guard let clip = activeClip, let index = timeline.clips.firstIndex(of: clip) else { return nil }
        return timeline.clips.count == 1 ? "Whole video" : "Clip \(index + 1) of \(timeline.clips.count)"
    }

    private func seconds(_ value: Double) -> String { String(format: "%.1f s", value) }
    var lengthNow: String { "Video is now \(Timecode.precise(editedDuration))" }

    /// Cuts the clip under the playhead in two.
    func split() {
        guard isLoaded else { return }
        let at = playhead
        if edit("Split", { $0.split(at: at) }) {
            selectedClip = timeline.clip(at: at + 0.001)
            say("Split at \(Timecode.precise(at)). \(timeline.clips.count) clips.", symbol: "scissors", offersUndo: true)
        } else if timeline.clip(at: at) == nil {
            refuse("The playhead is in a part that was cut out.")
        } else {
            refuse("Too close to the edge of a clip. Move the playhead further in to split.")
        }
    }

    /// Holds the picture at the playhead for a couple of seconds. One undo step.
    func addFreeze(seconds length: Double = 2) {
        guard isLoaded else { return }
        let at = playhead
        if edit("Freeze frame", { $0.freeze(at: at, duration: length) }) {
            say("Holding this picture for \(String(format: "%g", length)) s. \(lengthNow).", symbol: "snowflake", offersUndo: true)
        } else {
            refuse("A picture can only be held inside the video, not at its very end or in a cut part.")
        }
    }

    func removeFreeze(_ id: UUID) {
        if edit("Remove freeze", { $0.removeFreeze(id) }) { say("Held picture removed. \(lengthNow).", symbol: "snowflake", offersUndo: true) }
    }

    func setFreezeLength(_ length: Double, for id: UUID) {
        if edit("Freeze length", { $0.setFreezeLength(length, for: id) }) { say("Held for \(String(format: "%g", length)) s. \(lengthNow).", symbol: "snowflake", offersUndo: true) }
    }

    /// The held picture the playhead is on, if any.
    var freezeAtPlayhead: Freeze? { timeline.freezes.first { abs($0.at - playhead) < 0.12 } }

    /// Takes the active clip out.
    func deleteSelection() {
        guard isLoaded else { return }
        guard let clip = activeClip else { return refuse("The playhead is in a part that was cut out.") }
        // Never remove the last of the video.
        guard timeline.keptSpans.reduce(0, { $0 + $1.duration }) - clip.duration > EditTimeline.minimumPiece else {
            return refuse("This is the only clip. Split first (S), then delete the part you don't want.")
        }
        let resumeAt = clip.end
        if edit("Delete clip", { $0.cut(clip) }) {
            selectedClip = nil
            // Where the video resumes; after the last clip there is nothing to resume, so the end of what is left.
            let end = mapping.pieces.last?.source.end ?? 0
            seek(toSource: min(resumeAt, end))
            say("Removed \(seconds(clip.duration)). \(lengthNow).", symbol: "trash.fill", offersUndo: true)
        }
    }

    /// Drags one end of a piece on the timeline.
    func setEdge(of piece: TimeSpan, start: Bool, to time: Double) {
        if edit("Trim clip", { $0.setEdge(of: piece, start: start, to: time) }) {
            selectedClip = timeline.clips.first { start ? abs($0.end - piece.end) < 0.001 : abs($0.start - piece.start) < 0.001 }
            say("Clip trimmed. \(lengthNow).", symbol: "arrow.left.and.right", offersUndo: true)
        }
    }

    func restoreCut(at time: Double) {
        let length = timeline.cuts.first { $0.contains(time) }?.duration ?? 0
        if edit("Put back cut", { $0.restore(at: time) }) { say("Put back \(seconds(length)). \(lengthNow).", symbol: "arrow.uturn.backward.circle.fill", offersUndo: true) }
    }

    /// Plays the active clip, or every clip, at `factor` times normal speed.
    func setSpeed(_ factor: Double, wholeVideo: Bool = false) {
        guard isLoaded else { return }
        guard let span = wholeVideo ? timeline.trim : activeClip else { return refuse("The playhead is in a part that was cut out.") }
        let target = wholeVideo || timeline.clips.count == 1 ? "The whole video" : (activeClipName ?? "This clip")
        let speed = String(format: "%g×", factor)
        if edit("Speed \(speed)", { $0.setSpeed(factor, over: span) }) {
            say("\(target) plays at \(speed). \(lengthNow).", symbol: "gauge.with.needle", offersUndo: true)
        } else {
            say("\(target) already plays at \(speed).", symbol: "info.circle.fill", tone: .info)
        }
    }

    /// The speed of the active clip.
    var currentSpeed: Double { timeline.speed(at: activeClip.map { ($0.start + $0.end) / 2 } ?? playhead) }

    func setTrim(start: Double? = nil, end: Double? = nil) {
        guard isLoaded else { return }
        let wanted = (start: start ?? timeline.trim.start, end: end ?? timeline.trim.end)
        guard wanted.end - wanted.start >= EditTimeline.minimumPiece else {
            return refuse(end == nil ? "The start has to be before the end. Move the playhead earlier." : "The end has to be after the start. Move the playhead later.")
        }
        let name = start != nil && end != nil ? "Trim" : (start != nil ? "Trim start" : "Trim end")
        if edit(name, { $0.setTrim(TimeSpan(wanted.start, wanted.end)) }) {
            let what: String
            if start != nil && end == nil { what = "Video now starts at \(Timecode.precise(timeline.trim.start))" }
            else if end != nil && start == nil { what = "Video now ends at \(Timecode.precise(timeline.trim.end))" }
            else { what = "Trimmed" }
            say("\(what). Length \(Timecode.precise(editedDuration)).", symbol: "arrow.left.and.right", offersUndo: true)
        } else {
            say("The trim is already there.", symbol: "info.circle.fill", tone: .info)
        }
    }

    var isTrimmed: Bool { timeline.trim != TimeSpan(0, timeline.sourceDuration) }

    func resetTrim() {
        if edit("Reset trim", { $0.setTrim(TimeSpan(0, $0.sourceDuration)) }) { say("Trim removed. \(lengthNow).", symbol: "arrow.left.and.right", offersUndo: true) }
    }

    func resetAllEdits() {
        let changed = commit("Reset all edits") {
            $0.timeline = EditTimeline(sourceDuration: $0.timeline.sourceDuration)
            $0.framing = nil; $0.pointer = PointerStyle(); $0.zoom = ZoomTrack(); $0.webcam = WebcamStyle()
            $0.annotations = []; $0.captions = []; $0.audio = StudioAudio()
        }
        selectedClip = nil
        if changed { say("Everything is back to the original.", symbol: "arrow.counterclockwise.circle.fill", offersUndo: true) }
    }

    func setMusic(_ url: URL?) {
        guard commit(url == nil ? "Remove music" : "Add music", {
            $0.audio.musicPath = url?.path
            $0.audio.musicStart = 0; $0.audio.musicOffset = 0; $0.audio.musicLength = nil; $0.audio.musicMuted = false
        }) else { return }
        say(url.map { "Added \($0.lastPathComponent)." } ?? "Music removed.", symbol: "music.note", offersUndo: true)
    }
    func setMusicVolume(_ value: Double) {
        commit("Music volume") { $0.audio.musicVolume = StudioAudio.clamp(value); $0.audio.musicMuted = false }
    }
    func setOriginalVolume(_ value: Double) { commit("Video volume") { $0.audio.originalVolume = StudioAudio.clamp(value) } }

    // MARK: Sound tracks

    /// How many sound tracks the video itself has: a recording can keep the Mac's sound and the microphone apart.
    var soundTrackCount: Int { trackWaveforms.count }

    func trackName(_ index: Int) -> String {
        if soundTrackCount < 2 { return "Sound" }
        // CaptureDeck writes the Mac's sound first, then the microphone.
        if recording != nil, soundTrackCount == 2 { return index == 0 ? "Mac sound" : "Microphone" }
        return "Sound \(index + 1)"
    }

    private var percent: (Double) -> String { { "\(Int(($0 * 100).rounded()))%" } }

    func setTrackMuted(_ muted: Bool, track: Int) {
        var mix = audio.mix(ofTrack: track)
        mix.muted = muted
        if commit(muted ? "Mute track" : "Unmute track", { $0.audio.setMix(mix, ofTrack: track) }) {
            say("\(trackName(track)) \(muted ? "muted" : "unmuted").", symbol: muted ? "speaker.slash.fill" : "speaker.wave.2.fill", offersUndo: true)
        }
    }

    func setTrackVolume(_ value: Double, track: Int) {
        var mix = audio.mix(ofTrack: track)
        mix.volume = StudioAudio.clamp(value)
        mix.muted = false
        commit("Track volume") { $0.audio.setMix(mix, ofTrack: track) }
    }

    /// The loudness set for `clip` on one track (1 is as recorded).
    func clipVolume(track: Int, clip: TimeSpan) -> Double { audio.sectionVolume(track: track, at: (clip.start + clip.end) / 2) }

    /// The tracks a clip action applies to: the picked one, or all of them.
    private var targetTracks: [Int] { pickedTrack.map { [$0] } ?? Array(0..<soundTrackCount) }
    /// A track counts as picked only together with a picked clip.
    var pickedTrack: Int? { selectedClip == nil ? nil : selectedTrack.flatMap { $0 < soundTrackCount ? $0 : nil } }

    /// Makes the sound of the active clip louder or quieter, on one track or on all of them.
    func setClipVolume(_ value: Double, track: Int? = nil) {
        guard isLoaded else { return }
        guard soundTrackCount > 0 else { return refuse("This video has no sound of its own.") }
        guard let clip = activeClip else { return refuse("The playhead is in a part that was cut out.") }
        let tracks = track.map { [$0] } ?? targetTracks
        let volume = StudioAudio.clamp(value)
        let what = (tracks.count == 1 && soundTrackCount > 1 ? "\(trackName(tracks[0])) in " : "Sound of ") + (timeline.clips.count == 1 ? "the whole video" : (activeClipName ?? "this clip").lowercased())
        if commit("Clip volume", { edits in for t in tracks { edits.audio.setSectionVolume(volume, track: t, over: clip) } }) {
            say("\(what) \(volume == 0 ? "muted" : "at \(percent(volume))").", symbol: volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill", offersUndo: true)
        }
    }

    /// True when the active clip is silent on every track the action applies to.
    var isActiveClipMuted: Bool {
        guard let clip = activeClip, !targetTracks.isEmpty else { return false }
        return targetTracks.allSatisfy { clipVolume(track: $0, clip: clip) == 0 }
    }

    func toggleClipMute() { setClipVolume(isActiveClipMuted ? 1 : 0) }

    var hasClipVolumes: Bool { !audio.sections.isEmpty }
    func clearClipVolumes() {
        if commit("Reset clip volumes", { $0.audio.sections = [] }) { say("Every clip is back to its recorded loudness.", symbol: "speaker.wave.2.fill", offersUndo: true) }
    }

    func setFade(in fadeIn: Double? = nil, out fadeOut: Double? = nil) {
        let value = { (v: Double) in (min(max(v, 0), StudioAudio.maximumFade) * 10).rounded() / 10 }
        let name = fadeIn != nil ? "Fade in" : "Fade out"
        if commit(name, { edits in
            if let fadeIn { edits.audio.fadeIn = value(fadeIn) }
            if let fadeOut { edits.audio.fadeOut = value(fadeOut) }
        }) {
            let seconds = value(fadeIn ?? fadeOut ?? 0)
            say(seconds > 0 ? "\(name): \(String(format: "%.1f", seconds)) s." : "\(name) removed.", symbol: "waveform", offersUndo: true)
        }
    }

    // MARK: Music

    private func loadMusicInfo() {
        musicTask?.cancel()
        musicWaveform = []
        musicFileDuration = 0
        guard let url = audio.musicURL else { return }
        musicTask = Task { [weak self] in
            let asset = AVURLAsset(url: url)
            let length = (try? await asset.load(.duration).seconds) ?? 0
            if Task.isCancelled { return }
            self?.musicFileDuration = length.isFinite ? length : 0
            if let self, !(length >= StudioAudio.shortestMusic), self.musicProblem == nil, FileManager.default.fileExists(atPath: url.path) {
                let problem = "\(url.lastPathComponent) is empty or too short to be heard."
                self.musicProblem = problem
                self.refuse(problem)
                return
            }
            let bars = await Task.detached(priority: .utility) { await Waveform.peaks(of: asset, buckets: 600) }.value
            if !Task.isCancelled { self?.musicWaveform = bars }
        }
    }

    /// Where the music plays, in seconds of the edited video.
    var musicSpan: TimeSpan? {
        guard audio.musicPath != nil, musicFileDuration > 0 else { return nil }
        return audio.musicSpan(videoDuration: editedDuration, fileDuration: musicFileDuration)
    }

    /// Moves the music to begin at `time` of the edited video, keeping what is played of the file.
    func moveMusic(to time: Double) {
        guard audio.musicPath != nil else { return }
        let start = min(max(0, time), max(0, editedDuration - StudioAudio.shortestMusic))
        if commit("Move music", { $0.audio.musicStart = (start * 100).rounded() / 100 }) {
            say("Music starts at \(Timecode.precise(start)).", symbol: "music.note", offersUndo: true)
        }
    }

    /// Sets where the music begins and ends, in seconds of the edited video. Dragging the beginning skips into the file, as trimming does.
    func trimMusic(to span: TimeSpan) {
        guard audio.musicPath != nil, musicFileDuration > 0, let now = musicSpan else { return }
        var offset = audio.musicOffset + (span.start - now.start)
        var start = span.start
        if offset < 0 { start -= offset; offset = 0 }                          // there is nothing before the start of the file
        offset = min(offset, max(0, musicFileDuration - StudioAudio.shortestMusic))
        start = max(0, start)
        var length = max(StudioAudio.shortestMusic, span.end - start)
        if !audio.musicLoops { length = min(length, musicFileDuration - offset) }
        if commit("Trim music", { $0.audio.musicStart = start; $0.audio.musicOffset = offset; $0.audio.musicLength = length }) {
            say("Music plays from \(Timecode.precise(start)) to \(Timecode.precise(min(editedDuration, start + length))).", symbol: "music.note", offersUndo: true)
        }
    }

    func resetMusicTiming() {
        if commit("Reset music timing", { $0.audio.musicStart = 0; $0.audio.musicOffset = 0; $0.audio.musicLength = nil }) {
            say("Music starts with the video again.", symbol: "music.note", offersUndo: true)
        }
    }

    func setMusicMuted(_ muted: Bool) {
        if commit(muted ? "Mute music" : "Unmute music", { $0.audio.musicMuted = muted }) {
            say("Music \(muted ? "muted" : "unmuted").", symbol: muted ? "speaker.slash.fill" : "music.note", offersUndo: true)
        }
    }

    func setMusicLoops(_ loops: Bool) {
        // A length chosen for a single play is dropped, so a loop really does run to the end.
        if commit(loops ? "Loop music" : "Stop looping", { $0.audio.musicLoops = loops; $0.audio.musicLength = nil }) {
            say(loops ? "Music repeats until the video ends." : "Music plays once.", symbol: "repeat", offersUndo: true)
        }
    }

    func setMusicFade(in fadeIn: Double? = nil, out fadeOut: Double? = nil) {
        let value = { (v: Double) in (min(max(v, 0), StudioAudio.maximumFade) * 10).rounded() / 10 }
        commit(fadeIn != nil ? "Music fade in" : "Music fade out") { edits in
            if let fadeIn { edits.audio.musicFadeIn = value(fadeIn) }
            if let fadeOut { edits.audio.musicFadeOut = value(fadeOut) }
        }
    }

    func setShowsCaptions(_ on: Bool) { commit(on ? "Show captions" : "Hide captions") { $0.showsCaptions = on } }
    func setCaptionText(_ text: String, for id: UUID) {
        commit("Caption text") { $0.captions = $0.captions.map { var c = $0; if c.id == id { c.text = text }; return c } }
    }
    func removeCaption(_ id: UUID) {
        if commit("Remove caption", { $0.captions.removeAll { $0.id == id } }) { say("Caption removed.", symbol: "captions.bubble", offersUndo: true) }
    }
    func clearCaptions() {
        captionMessage = nil
        if commit("Remove all captions", { $0.captions = [] }) { say("All captions removed.", symbol: "captions.bubble", offersUndo: true) }
    }

    private func addCaptions(_ lines: [Caption], name: String) {
        if commit(name, { $0.captions = lines }) { say("\(lines.count) caption\(lines.count == 1 ? "" : "s") added.", symbol: "captions.bubble", offersUndo: true) }
    }

    /// Writes the captions of the edited video as an SRT file.
    func exportSRT(to url: URL) {
        do {
            try CaptionFiles.srt(captions, mapping: mapping).write(to: url, atomically: true, encoding: .utf8)
            captionMessage = nil
            say("Saved \(url.lastPathComponent).")
        } catch { captionMessage = "The captions could not be saved: \(error.localizedDescription)" }
    }

    func importSRT(from url: URL) {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { captionMessage = "That file could not be read."; return }
        let lines = CaptionFiles.parse(srt: text)
        captionMessage = lines.isEmpty ? "No captions were found in that file." : nil
        if !lines.isEmpty { addCaptions(lines, name: "Open captions") }
    }

    /// Listens to the video's sound, on this Mac, and writes it down.
    func generateCaptions() {
        guard let url = sourceURL, isLoaded, !isTranscribing else { return }
        isTranscribing = true; captionMessage = nil
        transcription = Task { [weak self] in
            do {
                let heard = try await CaptionTranscriber.transcribe(url)
                if let self {
                    // Times heard in the file become places on the source clock.
                    let lines = self.isSingleSource ? heard : heard.flatMap { line in
                        self.sourceSpans(ofRecording: line.span).map { Caption(span: $0, text: line.text) }
                    }.sorted { $0.span.start < $1.span.start }
                    self.addCaptions(lines, name: "Make captions")
                }
            } catch is CancellationError {
            } catch {
                self?.captionMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            self?.isTranscribing = false
        }
    }

    /// Moves to where something just added is fully visible: at its very start it is still fading in, so nothing would seem to have happened.
    private func show(_ span: TimeSpan, after ease: Double) {
        pause()
        seek(toSource: min(span.start + ease, (span.start + span.end) / 2))
    }

    /// A label or box that shows for a few seconds from the playhead.
    func addAnnotation(_ kind: StudioAnnotation.Kind) {
        guard isLoaded else { return }
        let start = min(playhead, max(0, timeline.sourceDuration - 1))
        let item = StudioAnnotation(kind: kind, span: TimeSpan(start, min(timeline.sourceDuration, start + 3)))
        if commit("Add \(kind.title.lowercased())", { $0.annotations.append(item) }) {
            say("\(kind.title) added from \(Timecode.precise(item.span.start)) to \(Timecode.precise(item.span.end)).", symbol: kind == .text ? "textformat" : "rectangle.dashed", offersUndo: true)
            show(item.span, after: StudioAnnotation.fade)
        }
    }

    func updateAnnotation(_ item: StudioAnnotation) {
        commit("Change \(item.kind.title.lowercased())") { if let index = $0.annotations.firstIndex(where: { $0.id == item.id }) { $0.annotations[index] = item } }
    }

    func removeAnnotation(_ id: UUID) {
        let name = annotations.first { $0.id == id }?.kind.title ?? "Item"
        if commit("Remove \(name.lowercased())", { $0.annotations.removeAll { $0.id == id } }) { say("\(name) removed.", symbol: "trash.fill", offersUndo: true) }
    }

    /// Changes how the camera bubble looks.
    func setWebcamStyle(_ style: WebcamStyle) {
        guard hasWebcam else { return }
        commit("Camera") { $0.webcam = style }
    }

    /// Magnifies the screen around each click that was recorded.
    func autoZoom() {
        guard let pointerTrack, !pointerTrack.clicks.isEmpty else { zoomMessage = "This video has no recorded clicks to follow."; return }
        var made = ZoomTrack.fromClicks(pointerTrack, scale: zoomScale, sourceDuration: fileDuration)
        if !isSingleSource {
            // The clicks are on the recording's own clock; put each zoom where that part of the recording now is.
            made = ZoomTrack(segments: made.segments.flatMap { segment in
                sourceSpans(ofRecording: segment.span).map { var copy = segment; copy.id = UUID(); copy.span = $0; return copy }
            })
        }
        zoomMessage = made.isEmpty ? "The clicks were too close to the start or end to zoom." : nil
        if commit("Zoom on clicks", { $0.zoom = made }), !made.isEmpty {
            say("\(made.segments.count) zoom\(made.segments.count == 1 ? "" : "s") made from your clicks.", symbol: "plus.magnifyingglass", offersUndo: true)
        }
    }

    /// A zoom of a few seconds from the playhead, around the pointer if it was recorded, else the middle.
    func addZoomAtPlayhead() {
        guard isLoaded else { return }
        let start = min(playhead, max(0, timeline.sourceDuration - ZoomTrack.shortest))
        let end = min(timeline.sourceDuration, start + 2.5)
        guard end - start >= ZoomTrack.shortest else { zoomMessage = "There is no room for a zoom here."; return }
        let at = pointerPosition(atSource: start) ?? (x: 0.5, y: 0.5)
        let segment = ZoomSegment(span: TimeSpan(start, end), x: at.x, y: at.y, scale: zoomScale)
        let replaced = zoomTrack.segments.contains { $0.span.overlap(segment.span) != nil }
        zoomMessage = nil
        if commit("Add zoom", { $0.zoom.add(segment) }) {
            say("\(String(format: "%g×", zoomScale)) zoom from \(Timecode.precise(start)) to \(Timecode.precise(end))" + (replaced ? ", replacing the one there." : "."), symbol: "plus.magnifyingglass", offersUndo: true)
            show(segment.span, after: ZoomTrack.ramp)
        }
    }

    func removeZoom(_ id: UUID) {
        if commit("Remove zoom", { $0.zoom.remove(id) }) { say("Zoom removed.", symbol: "minus.magnifyingglass", offersUndo: true) }
    }
    func clearZooms() {
        zoomMessage = nil
        if commit("Remove all zooms", { $0.zoom = ZoomTrack() }) { say("All zooms removed.", symbol: "minus.magnifyingglass", offersUndo: true) }
    }
    func setZoomScale(_ scale: Double, for id: UUID) { commit("Zoom amount") { $0.zoom.setScale(scale, for: id) } }

    /// Changes how the recorded pointer looks. The picture updates at once.
    func setPointerStyle(_ style: PointerStyle) {
        guard pointerTrack != nil else { return }
        commit("Pointer") { $0.pointer = style }
    }

    /// Changes the background around the video. The picture updates at once; the edits are kept as they are.
    func setFraming(_ style: BeautifyStyle?) {
        let style = style.flatMap { $0.isPlain ? nil : $0 }
        commit("Background") { $0.framing = style }
    }

    // MARK: Player

    /// Swaps in new loudness settings without rebuilding the video.
    private func updateMix() async {
        guard let item = player.currentItem else { return }
        let sound = audio, mapping = self.mapping, tracks = soundTrackCount * (mapping.pieces.contains { $0.overlap > 0 } ? 2 : 1)
        var forMix = sound
        if musicProblem != nil { forMix.musicPath = nil }
        let mix = try? await StudioComposition.audioMix(for: item.asset, audio: forMix, mapping: mapping, sourceTracks: tracks)
        if sound == audio, player.currentItem === item { item.audioMix = mix }
    }

    /// Rebuilds what plays after a change to the timing. The playhead stays on the same moment of the original.
    /// Returns false only if the edited video could not be built. A rebuild that was replaced by a newer one is not a failure.
    @discardableResult
    func updatePlayer(resumePlaying: Bool) async -> Bool {
        rebuild?.cancel()
        guard let asset else { return false }
        // While cropping, the whole of the clip is shown with nothing around or over it, so the box can be drawn on it.
        let cropping = cropEditing != nil || isErasing
        let timeline = self.timeline, framing = cropping ? nil : self.framing, pointer = cropping ? nil : self.pointerSetup, zoom = cropping ? ZoomTrack() : self.zoomTrack
        let webcam = cropping ? nil : self.webcamSetup, notes = cropping ? [] : self.shownLabels, sound = self.audio, clips = withMasks(self.previewSequence)
        let task = Task { [weak self] () -> Bool in
            self?.isUpdating = true
            defer { self?.isUpdating = false }
            do {
                let playable: StudioPlayable
                var badMusic: String?
                do {
                    playable = try await StudioComposition.playable(asset: asset, timeline: timeline, framing: framing, pointer: pointer, zoom: zoom, webcam: webcam, annotations: notes, audio: sound, sequence: clips)
                } catch let error where sound.musicPath != nil && !Task.isCancelled && (error as? StudioError) != .nothingLeft {
                    // A music file that was moved or has no sound must not take the whole video down: play without it and say so.
                    var silent = sound
                    silent.musicPath = nil
                    playable = try await StudioComposition.playable(asset: asset, timeline: timeline, framing: framing, pointer: pointer, zoom: zoom, webcam: webcam, annotations: notes, audio: silent, sequence: clips)
                    badMusic = sound.musicURL?.lastPathComponent
                }
                try Task.checkCancellation()
                guard let self else { return false }
                let problem = badMusic.map { "\($0) cannot be used. It may have been moved, or it has no sound." }
                if let problem, problem != self.musicProblem { self.refuse(problem) }
                // "Empty or too short" is found when the file is read, and must not be wiped by a rebuild that managed without it.
                if problem != nil || self.musicFileDuration >= StudioAudio.shortestMusic || sound.musicPath == nil { self.musicProblem = problem }
                let item = AVPlayerItem(asset: playable.composition)
                item.audioTimePitchAlgorithm = playable.keepsPitch ? .spectral : .varispeed
                item.videoComposition = playable.videoComposition
                self.liveLooks = StudioFraming.liveLooks(of: playable.videoComposition)
                item.audioMix = playable.audioMix
                self.player.replaceCurrentItem(with: item)
                if let endObserver = self.endObserver { NotificationCenter.default.removeObserver(endObserver) }
                self.endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.isPlaying = false }
                }
                self.seeking = false
                // The playhead may have moved while this was being built: go where it is now, not where it was.
                self.pendingSeek = timeline.mapping.editedTime(forSource: self.playhead)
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

    /// What a moment of the source clock is read from, for pictures of the timeline.
    private func pictureSources() -> [(url: URL, time: Double, still: Bool)] {
        let count = 36, length = sequence.duration
        guard length > 0 else { return [] }
        return (0..<count).compactMap { index in
            sequence.fileTime(at: length * (Double(index) + 0.5) / Double(count)).map { ($0.clip.url, $0.seconds, $0.clip.kind == .image) }
        }
    }

    func loadThumbnails(_ asset: AVURLAsset) {
        thumbnailTask?.cancel()
        let wanted = pictureSources()
        let spacing = sequence.duration / Double(max(1, wanted.count))
        thumbnailTask = Task { [weak self] in
            // Six at a time, so the strip fills in as it is read. A run of frames from one file shares one reader.
            var images: [NSImage] = []
            var index = 0
            while index < wanted.count {
                let url = wanted[index].url
                var end = index + 1
                while end < wanted.count, end < index + 6, wanted[end].url == url { end += 1 }
                let pictures = await StudioDocument.smallFrames(url, at: wanted[index..<end].map(\.time), still: wanted[index].still, tolerance: spacing)
                if Task.isCancelled { return }
                images += pictures.map { $0.map { NSImage(cgImage: $0, size: .zero) } ?? NSImage(size: NSSize(width: 16, height: 9)) }
                self?.thumbnails = images
                index = end
            }
        }
    }

    nonisolated static func smallFrames(_ url: URL, at times: [Double], still: Bool, tolerance: Double) async -> [CGImage?] {
        if still {
            let picture = smallPicture(url)
            return Array(repeating: picture, count: times.count)
        }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 240, height: 135)
        generator.requestedTimeToleranceBefore = CMTime(seconds: tolerance, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = generator.requestedTimeToleranceBefore
        var result: [CGImage?] = []
        for time in times {
            if Task.isCancelled { break }
            result.append(try? await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image)
        }
        return result + Array(repeating: nil, count: times.count - result.count)
    }

    nonisolated static func smallPicture(_ url: URL) -> CGImage? {
        guard let file = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(file, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 240] as CFDictionary)
    }

    func loadWaveform(_ asset: AVURLAsset) {
        waveformTask?.cancel()
        let clips = sequence.clips, length = sequence.duration, buckets = 600
        guard length > 0 else { return }
        readTracks = []
        waveformTask = Task { [weak self] in
            var tracks = 0
            for clip in clips where clip.kind == .video { tracks = max(tracks, (try? await AVURLAsset(url: clip.url).loadTracks(withMediaType: .audio).count) ?? 0) }
            if Task.isCancelled { return }
            if self?.trackWaveforms.count != tracks { self?.trackWaveforms = Array(repeating: [], count: tracks) }
            for number in 0..<tracks {
                var bars = [Float](repeating: 0, count: buckets)
                var files: [String: (peaks: [Float], length: Double)] = [:]
                var cursor = 0.0
                for clip in clips {
                    defer { cursor += clip.duration }
                    guard clip.kind == .video else { continue }
                    if files[clip.path] == nil {
                        let url = clip.url
                        files[clip.path] = await Task.detached(priority: .utility) {
                            let file = AVURLAsset(url: url)
                            return (await Waveform.peaks(of: file, buckets: buckets, track: number), (try? await file.load(.duration).seconds) ?? 0)
                        }.value
                    }
                    if Task.isCancelled { return }
                    guard let file = files[clip.path], !file.peaks.isEmpty, file.length > 0 else { continue }
                    let first = Int(cursor / length * Double(buckets)), last = min(buckets, Int(((cursor + clip.duration) / length * Double(buckets)).rounded(.up)))
                    for index in first..<max(first, last) {
                        let time = clip.start + (Double(index) + 0.5) / Double(buckets) * length - cursor
                        bars[index] = file.peaks[min(buckets - 1, max(0, Int(time / file.length * Double(buckets))))]
                    }
                }
                if self?.trackWaveforms.indices.contains(number) == true {
                    self?.trackWaveforms[number] = bars.contains { $0 > 0 } ? bars : []
                    self?.readTracks.insert(number)
                }
            }
        }
    }

    // MARK: Markers

    /// Moments flagged with the marker hotkey while recording, in seconds of the original.
    var markers: [Double] { (pointerTrack?.marks ?? []).filter { $0.kind == .marker }.flatMap { sourceTimes(ofRecording: $0.time) }.sorted() }

    /// Jumps to the next (or previous) marker.
    func jumpToMarker(forward: Bool) {
        let all = markers
        guard let target = forward ? all.first(where: { $0 > playhead + 0.05 }) : all.last(where: { $0 < playhead - 0.05 }) else { refuse(all.isEmpty ? "This video has no markers." : "No more markers that way."); return }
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

    /// Writes the edits as they are now; safe to run on any thread, later.
    private func saveAction() -> (@Sendable () -> Void)? {
        guard !isDemo, !editsForgotten, let url = sourceURL else { return nil }
        let store = store, edits = self.edits, clips = savedClips
        return {
            store.save(edits.timeline, framing: edits.framing, pointer: edits.pointer, zoom: edits.zoom, webcam: edits.webcam, annotations: edits.annotations,
                       captions: edits.captions, showsCaptions: edits.showsCaptions, audio: edits.audio, clips: clips, canvas: edits.sequence.canvas,
                       looks: edits.sequence.looks, fades: [edits.sequence.fadeIn, edits.sequence.fadeOut], captionLook: edits.captionLook,
                       smoothSlowMotion: edits.sequence.smoothSlowMotion, keepsPitch: edits.sequence.keepsPitch, erases: edits.sequence.erases, for: url)
        }
    }

    private func scheduleSave() {
        if let save = saveAction() { saver.schedule(after: 0.8, save) }
    }

    private func persistNow() {
        if isLoaded, let save = saveAction() { saver.flush(save) }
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
        if musicProblem != nil {
            exportState = .failed("The music file cannot be used. Remove it under Audio, or put the file back.")
            return
        }
        dismissNotice()
        let timeline = self.timeline, format = exportFormat, quality = exportQuality, scale = exportScale, source = sourceURL, gif = gifOptions, framing = self.framing, pointer = self.pointerSetup, zoom = self.zoomTrack, webcam = self.webcamSetup, notes = self.shownLabels, sound = self.audio, clips = withMasks(self.sequence)
        exportState = .working(0)
        let mixes = format != .gif && mixesSoundTracks
        exportTask = Task { [weak self] in
            do {
                try await StudioExporter.export(asset: asset, sourceURL: source, timeline: timeline, to: destination, format: format, quality: quality, gif: gif, framing: framing, pointer: pointer, zoom: zoom, webcam: webcam, annotations: notes, audio: sound, scale: scale, mixesSoundTracks: mixes, sequence: clips) { value in
                    Task { @MainActor in if self?.isExporting == true { self?.exportState = .working(value) } }
                }
                let bytes = FileSizeText.size(of: destination)
                self?.exportState = .done(destination, bytes)
                self?.recents.add(destination)
                self?.recordingWasSaved(destination, bytes: bytes)
            } catch is CancellationError {
                self?.exportState = .idle
                self?.say("Export cancelled.", symbol: "xmark.circle.fill", tone: .info)
            } catch {
                self?.exportState = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
        }
    }

    func cancelExport() { exportTask?.cancel() }

    // MARK: Replacing the original

    /// Only for a video the user opened: not the sample, not a recording still being saved, not a picture.
    var canReplaceOriginal: Bool {
        guard isLoaded, !isDemo, recording == nil, !isExporting, hasEdits, let url = sourceURL else { return false }
        return ["mp4", "mov", "m4v"].contains(url.pathExtension.lowercased()) && FileManager.default.isWritableFile(atPath: url.path)
    }

    /// Saves the edited video over the file that was opened. The new file is written completely first, then the original goes to the
    /// Trash and the new one takes its name, so there is no moment with neither.
    func replaceOriginal(moveAside: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) {
        guard canReplaceOriginal, let original = sourceURL else { return }
        let ext = original.pathExtension.lowercased()
        exportFormat = ext == "mov" ? .mov : .mp4
        exportScale = .original
        exportQuality = .original
        let temporary = original.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).\(ext)")
        export(to: temporary)
        let writing = exportTask
        Task { [weak self] in
            await writing?.value
            guard let self, case .done = self.exportState else { try? FileManager.default.removeItem(at: temporary); return }
            do {
                self.player.pause()
                self.player.replaceCurrentItem(with: nil)
                // The edits are in the new file now; keeping them would apply them a second time.
                self.saver.cancelPending()
                self.editsForgotten = true
                try moveAside(original)
                try FileManager.default.moveItem(at: temporary, to: original)
                self.store.forget(for: original)
                self.load(url: original)
                await self.loadTask?.value
                self.say("\(original.lastPathComponent) now holds the edited video. The old one is in the Trash.", symbol: "checkmark.circle.fill")
            } catch {
                self.editsForgotten = false
                try? FileManager.default.removeItem(at: temporary)
                self.exportState = .failed("The original could not be replaced: \(error.localizedDescription)")
                _ = await self.updatePlayer(resumePlaying: false)
            }
        }
    }
    func dismissExportResult() { if !isExporting { exportState = .idle } }

    // MARK: A fresh recording

    var isUnsavedRecording: Bool { recording != nil }

    /// What the exported file will weigh, as the file itself (a copy) or an estimate (a re-encode); nil for GIF or before anything is open.
    var estimatedExportBytes: Int64? {
        guard isLoaded, let url = sourceURL else { return nil }
        return StudioExporter.estimatedBytes(sourceBytes: FileSizeText.size(of: url), timeline: timeline, format: exportFormat, quality: exportQuality,
                                             width: Int(videoSize.width), height: Int(videoSize.height), frameRate: frameRate, framing: framing, pointer: pointerSetup, zoom: zoomTrack, webcam: webcamSetup, annotations: shownLabels, audio: audio, scale: exportScale, sequenced: !isSingleSource || !sequence.hasPlainPicture)
    }

    /// Whether saving puts the recording's two sound tracks together.
    private var mixesSoundTracks: Bool { (recording?.mixesAudio ?? false) && soundTrackCount > 1 }

    /// Whether the video file is simply copied: nothing about the picture, timing or sound was changed.
    var isCopied: Bool { isSingleSource && sequence.hasPlainPicture && timeline.isUnedited && !StudioFraming.changesFrames(framing: framing, pointer: pointerSetup, zoom: zoomTrack, webcam: webcamSetup, annotations: shownLabels) && audio.isDefault && exportScale == .original }
    /// A copy weighs what the original does; putting two sound tracks together changes that a little.
    var estimateIsExact: Bool { isCopied && !mixesSoundTracks }

    /// The picture size a file saved now would have, for the chosen size (or the one given).
    func exportSize(for scale: StudioScale? = nil) -> CGSize {
        let framed = StudioFraming.outputSize(forVideo: videoSize, style: framing)
        guard exportFormat != .gif else {
            let factor = min(1, Double(gifOptions.maximumWidth) / max(framed.width, 1))
            return CGSize(width: (framed.width * factor).rounded(), height: (framed.height * factor).rounded())
        }
        return (scale ?? exportScale).apply(to: framed)
    }

    /// Everything that decides how big the saved file is; when it changes, the size is measured again.
    struct SizeKey: Equatable {
        let edits: StudioEdits
        let scale: StudioScale
        let quality: StudioQuality
        let format: ExportFormat
        let gif: GIFOptions
        let source: URL?
    }

    var sizeKey: SizeKey { SizeKey(edits: edits, scale: exportScale, quality: exportQuality, format: exportFormat, gif: gifOptions, source: sourceURL) }

    /// A GIF this long is refused at export, so there is no size to give.
    var isTooLongForGIF: Bool { exportFormat == .gif && mapping.duration > GIFOptions.maximumDuration }

    /// Encodes a sample with the current choices to say what the file will weigh. Nil when it cannot be done.
    func measureExportBytes() async -> Int64? {
        guard let asset, isLoaded, !isExporting, mapping.duration > 0 else { return nil }
        if exportFormat == .gif {
            guard !isTooLongForGIF else { return nil }                              // a GIF has no sound, so a missing music file does not matter
            return try? await StudioExporter.sampledGIFBytes(asset: asset, timeline: timeline, gif: gifOptions, framing: framing, pointer: pointerSetup,
                                                             zoom: zoomTrack, webcam: webcamSetup, annotations: shownLabels, sequence: withMasks(sequence))
        }
        guard musicProblem == nil else { return nil }
        return try? await StudioExporter.sampledBytes(asset: asset, timeline: timeline, quality: exportQuality, scale: exportScale, framing: framing, pointer: pointerSetup,
                                                      zoom: zoomTrack, webcam: webcamSetup, annotations: shownLabels, audio: audio, sequence: withMasks(sequence))
    }

    /// Whether that size is bigger than the picture really is.
    func enlarges(_ scale: StudioScale) -> Bool { scale.enlarges(StudioFraming.outputSize(forVideo: videoSize, style: framing)) }

    /// The size on disk of the video that was opened.
    var sourceBytes: Int64 { sourceURL.map { FileSizeText.size(of: $0) } ?? 0 }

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

    func schedule(after delay: TimeInterval, _ save: @escaping @Sendable () -> Void) {
        let mine = lock.withLock { generation += 1; return generation }
        queue.asyncAfter(deadline: .now() + delay) { [self] in
            guard lock.withLock({ generation }) == mine else { return }
            save()
        }
    }

    /// Drops any save that is still waiting.
    func cancelPending() { lock.withLock { generation += 1 } }

    /// Saves now, and cancels anything still waiting.
    func flush(_ save: @Sendable () -> Void) {
        lock.withLock { generation += 1 }
        queue.sync { save() }
    }
}
