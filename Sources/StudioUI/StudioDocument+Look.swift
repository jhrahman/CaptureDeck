import AVFoundation
import EditorEngine
import Foundation
import StudioEngine

/// Crop, turn and placement of clips, and the shape of the finished picture.
extension StudioDocument {
    /// The stretch a change to the picture applies to: the picked clip, or the one under the playhead.
    var lookSpan: TimeSpan? { cropEditing ?? activeClip }

    /// The look of the active clip.
    var activeLook: ClipLook { lookSpan.map { sequence.looks.look(at: ($0.start + $0.end) / 2) } ?? ClipLook() }

    /// Changes the look of the active clip as one step (drags wrap these in a gesture).
    func setLook(_ name: String, _ change: (inout ClipLook) -> Void) {
        guard let span = lookSpan else { return }
        var look = activeLook
        change(&look)
        let done = look.tidied
        commit(name) { $0.sequence.looks.set(done, over: span) }
    }

    func rotate(clockwise: Bool) {
        setLook("Rotate") { look in
            look.turns += clockwise ? 1 : 3
            // The crop turns with the picture.
            let c = look.crop
            look.crop = clockwise ? CGRect(x: 1 - c.maxY, y: c.minX, width: c.height, height: c.width)
                                  : CGRect(x: c.minY, y: 1 - c.maxX, width: c.height, height: c.width)
        }
        if cropEditing != nil { Task { await updatePlayer(resumePlaying: false) } }
    }

    func flip(horizontal: Bool) {
        setLook(horizontal ? "Flip left to right" : "Flip top to bottom") { look in
            let c = look.crop
            if horizontal { look.flipHorizontal.toggle(); look.crop.origin.x = 1 - c.maxX }
            else { look.flipVertical.toggle(); look.crop.origin.y = 1 - c.maxY }
        }
        if cropEditing != nil { Task { await updatePlayer(resumePlaying: false) } }
    }

    func resetLook() {
        setLook("Reset crop and rotation") { $0 = ClipLook() }
        if cropEditing != nil { Task { await updatePlayer(resumePlaying: false) } }
    }

    /// Gives every clip the active clip's look.
    func applyLookToAllClips() {
        let look = activeLook
        let whole = TimeSpan(0, timeline.sourceDuration)
        if commit("Same crop for every clip", { $0.sequence.looks.set(look, over: whole) }) {
            say("Every clip now has this crop and placement.", symbol: "rectangle.on.rectangle", offersUndo: true)
        }
    }

    func setCanvas(_ canvas: CanvasSpec?) {
        if commit("Picture size", { $0.sequence.canvas = canvas }) {
            say(canvas.map { "\($0.name): \($0.width) × \($0.height)." } ?? "Back to the video's own size.", symbol: "aspectratio", offersUndo: true)
        }
    }

    // MARK: Colour

    func setColors(_ name: String, _ change: (inout ClipColors) -> Void) { setLook(name) { change(&$0.colors) } }

    /// Shows the clips as recorded while held, to compare.
    func setComparing(_ on: Bool) {
        guard on != isComparing, isLoaded else { return }
        isComparing = on
        let looks = on ? sequence.looks.map { segment in var copy = segment; copy.look.colors = ClipColors(); copy.look.cutout = nil; return copy } : sequence.looks
        _ = showLooks(looks)
    }

    // MARK: Motion

    func setSmoothSlowMotion(_ on: Bool) { commit(on ? "Smooth slow motion" : "Plain slow motion") { $0.sequence.smoothSlowMotion = on } }
    func setKeepsPitch(_ on: Bool) { commit(on ? "Keep voice pitch" : "Let pitch follow speed") { $0.sequence.keepsPitch = on } }

    // MARK: Transitions

    /// The join a transition from the panel goes to: the one picked, or else the one nearest the playhead.
    var activeJoin: Double? {
        let joins = timeline.joins
        if let selectedJoin, let found = joins.first(where: { abs($0 - selectedJoin) < 0.001 }) { return found }
        return joins.min { abs($0 - playhead) < abs($1 - playhead) }
    }

    var activeTransition: ClipTransition? { activeJoin.flatMap { timeline.transition(at: $0) } }

    /// Puts a transition at the picked join and plays it. With only one clip there is no join yet, so the video is first split at the
    /// playhead (or in the middle, at its very start or end); that and the transition are one step of undo.
    func setTransition(_ kind: TransitionKind?, at join: Double? = nil, duration: Double? = nil) {
        guard isLoaded else { return }
        var target = join ?? activeJoin
        var split = false
        beginGesture()
        defer { endGesture() }
        if target == nil {
            guard let kind else { return }
            let middle = activeClip.map { ($0.start + $0.end) / 2 } ?? timeline.sourceDuration / 2
            for time in [playhead, middle] where target == nil {
                let inside = timeline.clip(at: time).map { time - $0.start >= 0.6 && $0.end - time >= 0.6 } ?? false
                if inside, edit("Split", { $0.split(at: time) }) { target = time; split = true }
            }
            guard target != nil else {
                say("This video is too short to split. Add another clip to put a \(kind.title.lowercased()) between them.", symbol: "exclamationmark.circle.fill", tone: .warning)
                return
            }
        }
        guard let target else { return }
        let length = duration ?? timeline.transition(at: target)?.duration ?? ClipTransition.standard
        let changed = edit(kind.map { "\($0.title) transition" } ?? "Remove transition", { $0.setTransition(kind, duration: length, at: target) })
        selectedJoin = target
        if changed {
            say(kind.map { "\($0.title) added" + (split ? " at a new split" : "") + ". \(lengthNow)." } ?? "Transition removed. \(lengthNow).",
                symbol: "square.on.square", offersUndo: true)
        }
        if kind != nil { previewTransition() }
    }

    /// Plays from just before the picked transition to just after it.
    func previewTransition() {
        guard let join = activeJoin, timeline.transition(at: join) != nil else { return }
        previewTask?.cancel()
        previewTask = Task { [weak self] in
            // The edited video may still be being put together.
            try? await Task.sleep(nanoseconds: 60_000_000)
            while self?.isUpdating == true { try? await Task.sleep(nanoseconds: 30_000_000) }
            guard let self, !Task.isCancelled, let piece = self.mapping.pieces.first(where: { $0.overlap > 0 && abs($0.source.start - join) < 0.001 }) else { return }
            let from = max(0, piece.start - 0.8), to = min(self.editedDuration - 0.05, piece.start + piece.overlap + 0.8)
            self.pause()
            self.seek(toSource: self.mapping.sourceTime(forEdited: from))
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled, self.player.currentItem != nil else { return }
            self.togglePlay()
            while !Task.isCancelled, self.isPlaying, self.player.currentTime().seconds < to { try? await Task.sleep(nanoseconds: 30_000_000) }
            if !Task.isCancelled { self.pause() }
        }
    }

    /// Whether a dissolve or wipe at the picked join would show almost nothing: the second clip carries straight on from the first, so
    /// the two pictures blended are nearly the same.
    var transitionHardlyShows: Bool {
        guard let join = activeJoin, let kind = activeTransition?.kind, [.dissolve, .wipeLeft, .wipeRight].contains(kind),
              let before = sequence.fileTime(at: join - 0.002), let after = sequence.fileTime(at: join + 0.002),
              timeline.isKeptAround(join) else { return false }
        return before.clip.path == after.clip.path && before.clip.kind == .video && abs(before.seconds - after.seconds) < 0.05
    }

    func setTransitionsEverywhere(_ kind: TransitionKind?) {
        let length = activeTransition?.duration ?? ClipTransition.standard
        if edit(kind == nil ? "Remove all transitions" : "Transition at every join", { $0.setTransitions(kind, duration: length) }) {
            say(kind.map { "\($0.title) between every pair of clips. \(lengthNow)." } ?? "All transitions removed. \(lengthNow).", symbol: "square.on.square", offersUndo: true)
        }
    }

    /// The picture coming up from black at the start, and going to black at the end.
    func setPictureFade(in fadeIn: Double? = nil, out fadeOut: Double? = nil) {
        commit(fadeIn != nil ? "Fade from black" : "Fade to black") { edits in
            if let fadeIn { edits.sequence.fadeIn = max(0, fadeIn) }
            if let fadeOut { edits.sequence.fadeOut = max(0, fadeOut) }
        }
    }

    // MARK: The crop box

    func beginCrop() {
        guard isLoaded, let span = activeClip else { return }
        pause()
        cropEditing = span
        beginGesture()                                           // the whole visit to the crop box is one step
        if !(playhead >= span.start && playhead < span.end) { seek(toSource: span.start) }
        Task { await updatePlayer(resumePlaying: false) }
    }

    func endCrop() {
        guard cropEditing != nil else { return }
        endGesture()
        cropEditing = nil
        Task { await updatePlayer(resumePlaying: false) }
    }

    /// The crop box, as fractions of the turned picture.
    func setCrop(_ rect: CGRect) { setLook("Crop") { $0.crop = rect } }

    /// The edits as the preview draws them: while cropping, the active clip whole, on a canvas of its own shape.
    var previewSequence: StudioSequence {
        if isErasing, let span = activeClip { return wholeClip(span, turned: false) }
        guard let span = cropEditing else {
            // With the controls open, the preview draws through the looks even while they are plain, so the first drag is live.
            guard wantsLiveLooks, sequence.looks.isEmpty else { return sequence }
            var ready = sequence
            ready.looks = [LookSegment(span: TimeSpan(0, timeline.sourceDuration), look: ClipLook())]
            return ready
        }
        return wholeClip(span, turned: true)
    }

    /// The clip under `span` uncut and unplaced, on a canvas of its own shape: turned as its look has it, or as the file is.
    private func wholeClip(_ span: TimeSpan, turned: Bool) -> StudioSequence {
        var preview = sequence
        var whole = turned ? activeLook : ClipLook()
        if !turned { whole.colors = sequence.looks.look(at: (span.start + span.end) / 2).colors }
        whole.crop = CGRect(x: 0, y: 0, width: 1, height: 1)
        whole.straighten = 0; whole.fit = .fit; whole.zoom = 1; whole.panX = 0; whole.panY = 0; whole.cutout = nil
        preview.looks = [LookSegment(span: TimeSpan(0, timeline.sourceDuration), look: whole)]
        let size = LookGeometry.turned(clipSize(in: span), whole)
        preview.canvas = CanvasSpec(name: "Whole clip", width: Int(size.width), height: Int(size.height))
        preview.fadeIn = 0; preview.fadeOut = 0
        return preview
    }

    /// The shown size of the file under a stretch of the source.
    func clipSize(in span: TimeSpan) -> CGSize {
        guard let clip = sequence.fileTime(at: (span.start + span.end) / 2)?.clip else { return videoSize }
        if let known = clipSizes[clip.path] { return known }
        var size = videoSize
        if clip.kind == .image { size = StillClip.size(of: clip.url) ?? size }
        else {
            // Only the header is read, and only once for each file.
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: clip.url))
            generator.appliesPreferredTrackTransform = true
            var actual = CMTime.zero
            if let frame = try? generator.copyCGImage(at: .zero, actualTime: &actual) { size = CGSize(width: frame.width, height: frame.height) }
        }
        clipSizes[clip.path] = size
        return size
    }

    var wantsLiveLooks: Bool { panel == .picture || panel == .adjust || panel == .text || panel == .cutout || panel == .erase }

    /// Called when a tool is opened: gets the preview ready for live controls.
    func prepareTool() {
        if panel != .picture { endCrop() }
        if panel != .erase, isErasing { isErasing = false; Task { await updatePlayer(resumePlaying: false) } }
        if panel != .text { editingLabel = nil }
        if wantsLiveLooks, liveLooks == nil, isLoaded { Task { await updatePlayer(resumePlaying: isPlaying) } }
    }

    /// The size of the finished picture with a background around it, and where the video sits in it. Worked out once for each look.
    func stageLayout(_ style: BeautifyStyle) -> (CGSize, CGRect) {
        if let cached = stageCache, cached.style == style, cached.video == videoSize { return (cached.size, cached.inside) }
        guard let stage = BeautifyRenderer.stage(forVideo: videoSize, style: style) else { return (videoSize, CGRect(origin: .zero, size: videoSize)) }
        stageCache = (style, videoSize, stage.size, stage.video)
        return (stage.size, stage.video)
    }

    /// The size of the picture the crop box is drawn on.
    var videoCanvasWhileCropping: CGSize {
        guard let span = cropEditing else { return videoSize }
        return LookGeometry.turned(clipSize(in: span), activeLook)
    }

    /// Swaps the text and pictures drawn over the preview and redraws the frame. False when it has to be rebuilt first.
    func showLabels() -> Bool {
        guard let liveLooks, !isUpdating, let item = player.currentItem, let composition = item.videoComposition else { return false }
        // With nothing left to draw and no tool open, rebuild, so frames are no longer redrawn for nothing.
        guard !shownLabels.isEmpty || wantsLiveLooks else { return false }
        liveLooks.setAnnotations(shownLabels)
        if !isPlaying { item.videoComposition = (composition.mutableCopy() as! AVVideoComposition) }
        return true
    }

    var videoCanvasWhileErasing: CGSize { activeClip.map { clipSize(in: $0) } ?? videoSize }

    /// Swaps the looks the preview draws with and redraws the frame. False when the preview has to be rebuilt first.
    func showLooks(_ looks: [LookSegment], erases: [EraseItem]? = nil) -> Bool {
        guard let liveLooks, !isUpdating, let item = player.currentItem, let composition = item.videoComposition else { return false }
        // Plain again with no tool open: rebuild, so frames are no longer redrawn for nothing.
        guard !looks.isEmpty || !(erases ?? sequence.erases).isEmpty || wantsLiveLooks else { return false }
        liveLooks.set(looks)
        liveLooks.setErases(isComparing ? [] : erases ?? sequence.erases)
        if !isPlaying { item.videoComposition = (composition.mutableCopy() as! AVVideoComposition) }
        return true
    }
}
