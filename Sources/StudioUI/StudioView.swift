import AppKit
import CoreModels
import DesignSystem
import EditorEngine
import RecordingEngine
import StudioEngine
import SwiftUI
import UniformTypeIdentifiers

/// The Studio window's contents: a top bar, the stage, the transport, the inspector and the timeline.
struct StudioView: View {
    @ObservedObject var document: StudioDocument
    var openFile: () -> Void
    var export: () -> Void
    var reveal: (URL) -> Void
    @State private var dropTargeted = false
    @State private var recentRefresh = 0
    @AppStorage("studio.tipsDismissed") private var tipsDismissed = false

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()
            StudioToolStrip(document: document)
            Divider()
            if document.isLoaded, !tipsDismissed { tips }
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    stage
                    transport
                }
                Divider()
                StudioInspector(document: document, export: export)
                    .frame(width: 300)
            }
            Divider()
            StudioTimelineView(document: document)
                .padding(.vertical, 8)
                .background(Color(Theme.surface))
        }
        .background(Color(Theme.windowBackground))
        .overlay { if dropTargeted { dropOverlay } }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            guard !providers.isEmpty else { return false }
            StudioMedia.load(providers) { document.add($0) }
            return true
        }
    }

    /// Shown once, until dismissed: the few keys that do most of the work.
    private var tips: some View {
        HStack(spacing: 10) {
            Image(systemName: "lightbulb").foregroundStyle(Color(Theme.accent))
            Text("Drag the yellow handles to trim.   **S** splits at the playhead.   **Delete** removes a clip.   **M** mutes it.   **Esc** unpicks.   **⌘Z** undoes.")
                .font(.system(size: 12)).foregroundStyle(Color(Theme.textSecondary)).lineLimit(1)
            Spacer()
            Button("Got it") { tipsDismissed = true }.controlSize(.small)
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .background(Color(Theme.surface).opacity(0.6))
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack(spacing: 10) {
            Button { openFile() } label: { Label("Open Video", systemImage: "folder") }.help("Open a video to edit (⌘O)")
            Button { StudioMedia.choose(for: document) } label: { Label("Add Media", systemImage: "plus.rectangle.on.rectangle") }
                .disabled(!document.isLoaded).help("Add videos, pictures, music or subtitles (⌘I)")
            Spacer()
            HStack(spacing: 8) {
                Text(document.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                if document.isDemo {
                    Text("TRY IT").font(.system(size: 9, weight: .bold)).padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(Color(Theme.accent))).foregroundStyle(Color(Theme.textOnAccent))
                }
            }
            Spacer()
            Button { document.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                .disabled(!document.canUndo).help(document.undoName.map { "Undo \($0) (⌘Z)" } ?? "Undo (⌘Z)").accessibilityLabel("Undo")
            Button { document.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                .disabled(!document.canRedo).help(document.redoName.map { "Redo \($0) (⇧⌘Z)" } ?? "Redo (⇧⌘Z)").accessibilityLabel("Redo")
            if document.isUnsavedRecording {
                Button("Delete", role: .destructive) { confirmDiscard() }.help("Delete this recording")
                Button { export() } label: { Text("Save As") }.disabled(!document.canExport).help("Choose where to save (⌘E)")
                Button { document.saveRecording() } label: { Text("Save").fontWeight(.semibold) }
                    .buttonStyle(.borderedProminent).tint(Color(Theme.accent)).disabled(!document.canExport).help("Save into your recordings folder")
            } else {
                Button { export() } label: { Text("Export").fontWeight(.semibold) }
                    .buttonStyle(.borderedProminent).tint(Color(Theme.accent)).disabled(!document.canExport).help("Save the edited video (⌘E)")
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(Color(Theme.surface))
    }

    private func confirmDiscard() {
        let alert = NSAlert()
        alert.messageText = "Delete this recording?"
        alert.informativeText = "It is not saved anywhere else, so this cannot be undone."
        alert.addButton(withTitle: "Delete").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { document.discardRecording() }
    }

    // MARK: Stage

    private var stage: some View {
        ZStack {
            Color(Theme.canvasBackground)
            switch document.phase {
            case .empty: emptyState
            case .loading: ProgressView("Opening").controlSize(.regular)
            case .failed(let why): failure(why)
            case .ready:
                if document.mapping.pieces.isEmpty {
                    message("Everything is cut out", "Press ⌘Z to bring it back, or click a hatched stretch on the timeline.", symbol: "scissors")
                } else {
                    StudioPlayerView(player: document.player)
                        .contentShape(Rectangle())
                        .onTapGesture { NSApp.keyWindow?.makeFirstResponder(nil); document.togglePlay() }
                        .overlay { if document.cropEditing != nil { StudioCropOverlay(document: document) } }
                        .overlay { if document.cropEditing == nil, !document.isErasing, document.panel == .text, !document.isPlaying { StudioTextOverlay(document: document) } }
                        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                            // Pictures dropped on the video itself lie on top of it; anything else is added as usual.
                            StudioMedia.load(providers) { urls in
                                if urls.allSatisfy({ StudioFileKind($0) == .picture }) { urls.forEach { document.addPictureOverlay($0) } } else { document.add(urls) }
                            }
                            return !providers.isEmpty
                        }
                        .overlay { if document.isErasing, !document.isPlaying { StudioEraseOverlay(document: document) } }
                        .padding(document.cropEditing != nil ? 18 : 0)          // room for the handles at the edges
                        .overlay(alignment: .topTrailing) { if document.isUpdating { ProgressView().controlSize(.small).padding(10) } }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .overlay(alignment: .bottom) {
            VStack(spacing: 8) {
                if let notice = document.notice { StudioNoticeView(document: document, notice: notice).id(notice.id).transition(.opacity) }
                if document.exportState != .idle { StudioExportBanner(document: document, reveal: reveal) }
            }
            .padding(.bottom, 12).padding(.horizontal, 12)
            .animation(.easeOut(duration: 0.18), value: document.notice)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "film.stack").font(.system(size: 44, weight: .light)).foregroundStyle(Color(Theme.textSecondary))
            Text("Edit a screen recording").font(.system(size: 20, weight: .semibold))
            Text("Drop a video here, or open one. Cut out the slow parts, speed things up and export it, all on your Mac.")
                .font(.system(size: 13)).foregroundStyle(Color(Theme.textSecondary)).multilineTextAlignment(.center).frame(maxWidth: 380)
            HStack(spacing: 10) {
                Button { openFile() } label: { Text("Open Video").frame(minWidth: 110) }.buttonStyle(.borderedProminent).tint(Color(Theme.accent)).controlSize(.large)
                Button { document.loadDemo() } label: { Text("Try it with a sample").frame(minWidth: 130) }.controlSize(.large)
            }
            recentList
            Text("Nothing is uploaded. Your original file is never changed.").font(.system(size: 11)).foregroundStyle(Color(Theme.textSecondary))
        }
        .padding(30)
    }

    /// The last few videos, one click to open. Empty when there are none, so it takes no room.
    @ViewBuilder private var recentList: some View {
        let recent = Array(document.recentVideos().prefix(5))
        if !recent.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Recent").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color(Theme.textSecondary))
                    Spacer()
                    Button("Clear") { document.clearRecentVideos(); recentRefresh += 1 }.buttonStyle(.link).font(.system(size: 11))
                }
                ForEach(recent) { item in
                    Button { document.load(url: item.url) } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "film").frame(width: 16)
                            Text(item.title).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 8)
                            Text(item.date, style: .relative).font(.system(size: 10)).foregroundStyle(Color(Theme.textSecondary))
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).font(.system(size: 12))
                }
            }
            .frame(maxWidth: 340)
            .id(recentRefresh)
        }
    }

    private func failure(_ why: String) -> some View {
        message("This video could not be opened", why, symbol: "exclamationmark.triangle")
            .overlay(alignment: .bottom) {
                HStack { Button("Open Another") { openFile() }; Button("Try the sample") { document.loadDemo() } }.padding(.bottom, 40)
            }
    }

    private func message(_ title: String, _ detail: String, symbol: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 34, weight: .light)).foregroundStyle(Color(Theme.textSecondary))
            Text(title).font(.system(size: 16, weight: .semibold))
            Text(detail).font(.system(size: 12)).foregroundStyle(Color(Theme.textSecondary)).multilineTextAlignment(.center).frame(maxWidth: 360)
        }
    }

    private var dropOverlay: some View {
        RoundedRectangle(cornerRadius: 12).strokeBorder(Color(Theme.accent), style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
            .background(Color(Theme.accent).opacity(0.08)).padding(8).allowsHitTesting(false)
            .overlay { Text(document.isLoaded ? "Drop to add to the video" : "Drop to open").font(.system(size: 18, weight: .semibold)) }
    }

    // MARK: Transport

    private var transport: some View {
        HStack(spacing: 12) {
            Group {
                Button { document.step(frames: -1) } label: { Image(systemName: "backward.frame.fill") }.help("Back one frame (←)").accessibilityLabel("Back one frame")
                Button { document.togglePlay() } label: { Image(systemName: document.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 17)).frame(width: 20) }
                    .help("Play or pause (Space)").accessibilityLabel(document.isPlaying ? "Pause" : "Play")
                Button { document.step(frames: 1) } label: { Image(systemName: "forward.frame.fill") }.help("Forward one frame (→)").accessibilityLabel("Forward one frame")
            }
            .buttonStyle(.borderless)
            Divider().frame(height: 18)
            Button { document.split() } label: { Label("Split", systemImage: "scissors") }.help("Split at the playhead (S)")
            Button { document.deleteSelection() } label: { Label("Delete", systemImage: "trash") }
                .help("Remove \(document.activeClipName?.lowercased() ?? "the clip") (Delete)")
            if let held = document.freezeAtPlayhead {
                Button { document.removeFreeze(held.id) } label: { Label("Unfreeze", systemImage: "snowflake") }.help("Remove the held picture at the playhead (F)")
            } else {
                Button { document.addFreeze() } label: { Label("Freeze", systemImage: "snowflake") }.help("Hold this picture for two seconds (F)")
            }
            Spacer(minLength: 8)
            Text("\(Timecode.precise(document.editedPlayhead)) / \(Timecode.precise(document.editedDuration))")
                .font(.system(size: 12, design: .monospaced)).foregroundStyle(Color(Theme.textPrimary)).lineLimit(1).fixedSize()
            if document.isLoaded, abs(document.editedDuration - document.timeline.sourceDuration) > 0.05 {
                Text("was \(Timecode.precise(document.timeline.sourceDuration))").font(.system(size: 11)).foregroundStyle(Color(Theme.textSecondary)).lineLimit(1)
            }
        }
        .disabled(!document.isLoaded)
        .padding(.horizontal, 14).padding(.vertical, 8).background(Color(Theme.surface))
    }
}

// MARK: - Inspector

struct StudioInspector: View {
    @ObservedObject var document: StudioDocument
    var export: () -> Void

    private let speeds: [Double] = [0.25, 0.5, 1, 1.5, 2, 4, 8]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(document.panel.rawValue).font(.system(size: 13, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch document.panel {
                    case .media:
                        StudioMediaPanel(document: document)
                    case .edit:
                        clipSection
                        trimSection
                        Button { document.resetAllEdits() } label: { Label("Reset all edits", systemImage: "arrow.counterclockwise").frame(maxWidth: .infinity) }
                            .disabled(!document.hasEdits).help("Back to the original video. ⌘Z brings your edits back.")
                    case .picture:
                        StudioPicturePanel(document: document)
                    case .adjust:
                        StudioAdjustPanel(document: document)
                    case .transitions:
                        StudioTransitionsPanel(document: document)
                    case .text:
                        StudioTextPanel(document: document)
                        captionsSection
                    case .cutout:
                        StudioCutoutPanel(document: document)
                    case .erase:
                        StudioErasePanel(document: document)
                    case .look:
                        backgroundSection
                        if document.pointerTrack != nil { pointerSection }
                        if document.hasWebcam { webcamSection }
                    case .effects:
                        zoomSection
                    case .audio:
                        audioSection.disabled(!document.isLoaded)
                    case .export:
                        exportSection
                    case .history:
                        StudioHistoryPanel(document: document)
                    }
                }
                .padding(12)
            }
            .id(document.panel)                                        // each panel starts at its top
        }
        .background(Color(Theme.surface))
        .onChange(of: document.soundPicks) { _ in document.panel = .audio }
        .onChange(of: document.panel) { _ in document.prepareTool() }
    }

    private func card<Content: View>(_ title: String, symbol: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color(Theme.textSecondary))
            content()
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(Theme.raisedPanel)))
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(Color(Theme.textSecondary)).fixedSize(horizontal: false, vertical: true)
    }

    private func speedTitle(_ value: Double) -> String { String(format: "%g×", value) }

    // Clip

    private var clipSection: some View {
        card("Clip", symbol: "film") {
            if let clip = document.activeClip, document.isLoaded {
                HStack(alignment: .firstTextBaseline) {
                    Text(document.activeClipName ?? "Clip").font(.system(size: 14, weight: .semibold))
                    Spacer()
                    if document.selectedClip != nil, document.timeline.clips.count > 1 {
                        Button("Unpick") { document.selectedClip = nil }.buttonStyle(.link).font(.system(size: 11)).help("Esc")
                    }
                }
                Text("\(Timecode.precise(clip.start)) to \(Timecode.precise(clip.end))  (\(String(format: "%.1f", clip.duration)) s" +
                     (abs(document.currentSpeed - 1) > 0.001 ? ", plays \(String(format: "%.1f", clip.duration / document.currentSpeed)) s)" : ")"))
                    .font(.system(size: 11, design: .monospaced)).foregroundStyle(Color(Theme.textSecondary))
            } else {
                hint(document.isLoaded ? "The playhead is in a part that was cut out." : "Open a video to start.")
            }
            Text("Speed").font(.system(size: 11, weight: .medium)).foregroundStyle(Color(Theme.textSecondary))
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(speeds, id: \.self) { value in
                    let on = document.isLoaded && document.activeClip != nil && abs(document.currentSpeed - value) < 0.001
                    Button { document.setSpeed(value) } label: {
                        Text(speedTitle(value)).font(.system(size: 12, weight: on ? .bold : .medium))
                            .foregroundStyle(on ? Color(Theme.textOnAccent) : Color(Theme.textPrimary))
                            .frame(maxWidth: .infinity, minHeight: 26)
                            .background(RoundedRectangle(cornerRadius: 6).fill(on ? Color(Theme.accent) : Color.primary.opacity(0.1)))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Speed \(speedTitle(value))").accessibilityAddTraits(on ? .isSelected : [])
                }
            }.disabled(!document.isLoaded)
            if document.isLoaded {
                CustomSpeed(document: document)
                Toggle("Smooth slow motion", isOn: Binding(get: { document.sequence.smoothSlowMotion }, set: { document.setSmoothSlowMotion($0) }))
                    .font(.system(size: 12)).help("Blends from one frame to the next where the video is slowed down")
                Toggle("Keep voice pitch", isOn: Binding(get: { document.sequence.keepsPitch }, set: { document.setKeepsPitch($0) }))
                    .font(.system(size: 12)).help("Off: faster sounds higher and slower sounds lower")
            }
            if document.timeline.clips.count > 1 {
                HStack {
                    Button { document.moveActivePiece(by: -1) } label: { Label("Earlier", systemImage: "arrow.left").frame(maxWidth: .infinity) }
                        .help("Move this clip one place earlier (⌥←)")
                    Button { document.moveActivePiece(by: 1) } label: { Label("Later", systemImage: "arrow.right").frame(maxWidth: .infinity) }
                        .help("Move this clip one place later (⌥→)")
                }.disabled(document.activeClip == nil)
                Button("Use \(speedTitle(document.currentSpeed)) for every clip") { document.setSpeed(document.currentSpeed, wholeVideo: true) }
                    .font(.system(size: 11)).disabled(!document.isLoaded)
            }
            hint(document.timeline.clips.count > 1 ? "Click a clip on the timeline to change another one." : "Split the video (S) to give one part its own speed.")
            if let held = document.freezeAtPlayhead {
                Divider()
                Picker("Hold picture for", selection: Binding(get: { held.duration }, set: { document.setFreezeLength($0, for: held.id) })) {
                    ForEach(Array(Set([1, 2, 3, 5, 10, held.duration])).sorted(), id: \.self) { Text(String(format: "%g s", $0)).tag($0) }
                }
            }
        }
    }

    // Trim

    private var trimSection: some View {
        card("Trim", symbol: "arrow.left.and.right") {
            if document.isLoaded {
                HStack {
                    trimValue("Start", document.timeline.trim.start)
                    Spacer()
                    trimValue("End", document.timeline.trim.end)
                }
            }
            HStack {
                Button { document.setTrim(start: document.playhead) } label: { Text("Set start").frame(maxWidth: .infinity) }.help("Start the video at the playhead (I)")
                Button { document.setTrim(end: document.playhead) } label: { Text("Set end").frame(maxWidth: .infinity) }.help("End the video at the playhead (O)")
            }.disabled(!document.isLoaded)
            if document.isTrimmed {
                Button("Remove trim") { document.resetTrim() }.font(.system(size: 11))
            }
            hint("Uses where the playhead is now. You can also drag the yellow handles on the timeline.")
        }
    }

    private func trimValue(_ title: String, _ time: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 11)).foregroundStyle(Color(Theme.textSecondary))
            Button { document.seek(toSource: time) } label: { Text(Timecode.precise(time)).font(.system(size: 13, weight: .medium, design: .monospaced)) }
                .buttonStyle(.plain).help("Show this moment")
        }
    }

    // Background

    private var backgroundSection: some View {
        card("Background", symbol: "rectangle.inset.filled") {
            FramingControls(document: document)
        }
    }

    // Pointer

    private var pointerSection: some View {
        card("Pointer", symbol: "cursorarrow.click.2") {
            Toggle("Show the pointer", isOn: Binding(get: { document.pointerStyle.visible }, set: { value in
                var next = document.pointerStyle; next.visible = value; document.setPointerStyle(next) }))
            Picker("Size", selection: Binding(get: { document.pointerStyle.size }, set: { value in
                var next = document.pointerStyle; next.size = value; document.setPointerStyle(next) })) {
                Text("Small").tag(1.0); Text("Normal").tag(1.5); Text("Large").tag(2.0); Text("Extra large").tag(3.0)
            }
            Toggle("Click effect", isOn: Binding(get: { document.pointerStyle.clickEffect }, set: { value in
                var next = document.pointerStyle; next.clickEffect = value; document.setPointerStyle(next) }))
            Text("The pointer was recorded apart from the picture, so you can change it here.").font(.system(size: 11)).foregroundStyle(Color(Theme.textSecondary))
        }
        .disabled(!document.isLoaded)
    }

    // Camera

    private var webcamSection: some View {
        func change(_ edit: @escaping (inout WebcamStyle) -> Void) -> (() -> Void) { { var next = document.webcamStyle; edit(&next); document.setWebcamStyle(next) } }
        return card("Camera", symbol: "web.camera") {
            Toggle("Show the camera", isOn: Binding(get: { document.webcamStyle.visible }, set: { value in change { $0.visible = value }() }))
            Picker("Place", selection: Binding(get: { document.webcamStyle.corner }, set: { value in change { $0.corner = value }() })) {
                ForEach(WebcamCorner.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Picker("Size", selection: Binding(get: { document.webcamStyle.size }, set: { value in change { $0.size = value }() })) {
                Text("Small").tag(0.14); Text("Medium").tag(0.2); Text("Large").tag(0.3)
            }.pickerStyle(.segmented)
            Picker("Shape", selection: Binding(get: { document.webcamStyle.shape }, set: { value in change { $0.shape = value }() })) {
                ForEach(WebcamShape.allCases, id: \.self) { Text($0.title).tag($0) }
            }.pickerStyle(.segmented)
            Toggle("Mirror", isOn: Binding(get: { document.webcamStyle.mirrored }, set: { value in change { $0.mirrored = value }() }))
            Text("The camera was recorded as its own video, so it follows your cuts and speed changes.").font(.system(size: 11)).foregroundStyle(Color(Theme.textSecondary))
        }
        .disabled(!document.isLoaded)
    }

    // Sound

    @ViewBuilder private var audioSection: some View {
        if document.soundTrackCount > 0 {
            card("Video sound", symbol: "waveform") {
                ForEach(0..<document.soundTrackCount, id: \.self) { track in
                    let mix = document.audio.mix(ofTrack: track)
                    // With one track, the slider is the video's whole volume; with more, each has its own.
                    volumeRow(document.trackName(track), muted: mix.muted, value: document.soundTrackCount == 1 ? document.audio.originalVolume : mix.volume,
                              mute: { document.setTrackMuted(!mix.muted, track: track) },
                              set: { document.soundTrackCount == 1 ? document.setOriginalVolume($0) : document.setTrackVolume($0, track: track) })
                }
                if document.soundTrackCount > 1 {
                    HStack(spacing: 6) {
                        Image(systemName: "slider.horizontal.3").foregroundStyle(Color(Theme.textSecondary)).frame(width: 18)
                        Text("All").font(.system(size: 12)).frame(width: 52, alignment: .leading)
                        VolumeSlider(value: document.audio.originalVolume) { document.setOriginalVolume($0) }
                    }
                }
                Divider()
                fadeRow("Fade in", value: document.audio.fadeIn) { document.setFade(in: $0) }
                fadeRow("Fade out", value: document.audio.fadeOut) { document.setFade(out: $0) }
            }
            card("This clip's sound", symbol: "speaker.wave.2") {
                if let clip = document.activeClip {
                    HStack {
                        Text(document.activeClipName ?? "Clip").font(.system(size: 13, weight: .semibold))
                        Spacer()
                        Text(document.pickedTrack.map { document.trackName($0) } ?? "All sound").font(.system(size: 11)).foregroundStyle(Color(Theme.textSecondary))
                    }
                    ForEach(0..<document.soundTrackCount, id: \.self) { track in
                        if document.pickedTrack == nil || document.pickedTrack == track {
                            HStack {
                                Text(document.trackName(track)).font(.system(size: 12)).frame(width: 76, alignment: .leading).lineLimit(1)
                                VolumeSlider(value: document.clipVolume(track: track, clip: clip)) { document.setClipVolume($0, track: track) }
                            }
                        }
                    }
                    Button { document.toggleClipMute() } label: {
                        Label(document.isActiveClipMuted ? "Unmute this clip" : "Mute this clip", systemImage: document.isActiveClipMuted ? "speaker.wave.2.fill" : "speaker.slash.fill")
                            .frame(maxWidth: .infinity)
                    }.help("Mute or unmute the sound of this clip (M)")
                    if document.hasClipVolumes { Button("Reset every clip's volume") { document.clearClipVolumes() }.font(.system(size: 11)) }
                } else {
                    hint("The playhead is in a part that was cut out.")
                }
                hint("Split (S) to give one part its own volume, or drag the line on a sound lane.")
            }
        }
        card("Music or voice-over", symbol: "music.note") {
            if let problem = document.musicProblem {
                Label(problem, systemImage: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if let music = document.audio.musicURL {
                HStack {
                    Text(music.lastPathComponent).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button { document.setMusic(nil) } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain)
                        .foregroundStyle(Color(Theme.textSecondary)).help("Remove the music").accessibilityLabel("Remove the music")
                }
                volumeRow("Volume", muted: document.audio.musicMuted, value: document.audio.musicVolume,
                          mute: { document.setMusicMuted(!document.audio.musicMuted) }, set: { document.setMusicVolume($0) })
                if let span = document.musicSpan {
                    Text("Plays \(Timecode.precise(span.start)) to \(Timecode.precise(span.end)) of the video")
                        .font(.system(size: 11, design: .monospaced)).foregroundStyle(Color(Theme.textSecondary))
                }
                HStack {
                    Button { document.moveMusic(to: document.editedPlayhead) } label: { Text("Start at playhead").frame(maxWidth: .infinity) }
                    Button { document.resetMusicTiming() } label: { Text("Reset timing").frame(maxWidth: .infinity) }
                        .disabled(document.audio.musicStart == 0 && document.audio.musicOffset == 0 && document.audio.musicLength == nil)
                }.controlSize(.small)
                Toggle("Repeat until the video ends", isOn: Binding(get: { document.audio.musicLoops }, set: { document.setMusicLoops($0) })).font(.system(size: 12))
                fadeRow("Fade in", value: document.audio.musicFadeIn) { document.setMusicFade(in: $0) }
                fadeRow("Fade out", value: document.audio.musicFadeOut) { document.setMusicFade(out: $0) }
                Button { StudioMusic.choose(for: document) } label: { Text("Replace") }.controlSize(.small)
            } else {
                Button { StudioMusic.choose(for: document) } label: { Label("Add music or voice-over", systemImage: "plus").frame(maxWidth: .infinity) }
                hint("It gets its own lane on the timeline, where you can move and trim it.")
            }
        }
    }

    private func volumeRow(_ title: String, muted: Bool, value: Double, mute: @escaping () -> Void, set: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 6) {
            Button(action: mute) {
                Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill").foregroundStyle(muted ? Color.orange : Color(Theme.textPrimary)).frame(width: 18)
            }.buttonStyle(.plain).help(muted ? "Unmute" : "Mute").accessibilityLabel(muted ? "Unmute \(title)" : "Mute \(title)")
            Text(title).font(.system(size: 12)).frame(width: 52, alignment: .leading).lineLimit(1).help(title)
            VolumeSlider(value: value, commit: set).opacity(muted ? 0.5 : 1)
        }
    }

    private func fadeRow(_ title: String, value: Double, set: @escaping (Double) -> Void) -> some View {
        Picker(title, selection: Binding(get: { value }, set: set)) {
            ForEach(Array(Set([0, 0.5, 1, 2, 3, 5, value])).sorted(), id: \.self) { Text($0 == 0 ? "None" : String(format: "%g s", $0)).tag($0) }
        }.font(.system(size: 12))
    }

    // Captions

    private var captionsSection: some View {
        card("Captions", symbol: "captions.bubble") {
            HStack {
                Button { document.generateCaptions() } label: { Label(document.isTranscribing ? "Listening" : "Make captions", systemImage: "waveform") }
                    .disabled(document.isTranscribing).help("Writes down what is said, on this Mac")
                Button("Import") { openSRT() }.help("Open an .srt or .vtt file")
            }
            if document.isTranscribing { ProgressView().controlSize(.small) }
            if let message = document.captionMessage { Text(message).font(.system(size: 11)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            if !document.captions.isEmpty {
                Toggle("Show on the video", isOn: Binding(get: { document.showsCaptions }, set: { document.setShowsCaptions($0) }))
                ForEach(document.captions) { caption in
                    HStack(spacing: 6) {
                        Button(Timecode.precise(caption.span.start)) { document.seek(toSource: caption.span.start) }.buttonStyle(.link).font(.system(size: 10, design: .monospaced))
                        CommitField(title: "Caption", text: caption.text) { document.setCaptionText($0, for: caption.id) }.font(.system(size: 11))
                        Button { document.removeCaption(caption.id) } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain)
                            .foregroundStyle(Color(Theme.textSecondary))
                    }
                }
                HStack {
                    Menu("Export") {
                        Button("SubRip (.srt)") { saveSRT() }
                        Button("WebVTT (.vtt)") { saveVTT() }
                    }.fixedSize()
                    Button("Remove all") { document.clearCaptions() }
                }
                HStack {
                    Button("Split at playhead") { document.splitCaption() }.help("Divide the caption under the playhead in two")
                    Button("Join with next") { document.joinCaption() }.help("Join the caption under the playhead with the one after it")
                }.controlSize(.small)
                CaptionLookControls(document: document)
                HStack {
                    EmptyView()
                }
            }
            Text(document.captions.isEmpty ? "Captions are made on this Mac. The first time, macOS asks to allow speech recognition." : "The .srt file matches the edited video: cut parts are left out.")
                .font(.system(size: 11)).foregroundStyle(Color(Theme.textSecondary))
        }
        .disabled(!document.isLoaded)
    }

    private func saveSRT() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "srt") ?? .plainText]
        panel.nameFieldStringValue = document.suggestedFileName + ".srt"
        if panel.runModal() == .OK, let url = panel.url { document.exportSRT(to: url) }
    }

    private func openSRT() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ["srt", "vtt"].compactMap { UTType(filenameExtension: $0) }
        if panel.runModal() == .OK, let url = panel.url { document.importSRT(from: url) }
    }

    private func saveVTT() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "vtt") ?? .plainText]
        panel.nameFieldStringValue = document.suggestedFileName + ".vtt"
        if panel.runModal() == .OK, let url = panel.url { document.exportVTT(to: url) }
    }

    // Zoom

    private var zoomSection: some View {
        card("Zoom", symbol: "plus.magnifyingglass") {
            Picker("Zoom by", selection: $document.zoomScale) {
                Text("1.5×").tag(1.5); Text("2×").tag(2.0); Text("3×").tag(3.0)
            }.pickerStyle(.segmented)
            HStack {
                Button { document.autoZoom() } label: { Label("Zoom on clicks", systemImage: "cursorarrow.click.2") }
                    .disabled(document.pointerTrack?.clicks.isEmpty ?? true).help("Magnify the screen around each click that was recorded")
                Button { document.addZoomAtPlayhead() } label: { Label("Add here", systemImage: "plus") }.help("A zoom of a few seconds from the playhead")
            }
            if let message = document.zoomMessage { Text(message).font(.system(size: 11)).foregroundStyle(.orange) }
            ForEach(document.zoomTrack.segments) { segment in
                HStack(spacing: 6) {
                    Button { document.seek(toSource: segment.span.start) } label: {
                        Text("\(Timecode.precise(segment.span.start)) to \(Timecode.precise(segment.span.end))").font(.system(size: 11, design: .monospaced))
                    }.buttonStyle(.plain)
                    Spacer()
                    Menu(String(format: "%g×", segment.scale)) {
                        ForEach([1.5, 2.0, 3.0, 4.0], id: \.self) { value in Button(String(format: "%g×", value)) { document.setZoomScale(value, for: segment.id) } }
                    }.menuStyle(.borderlessButton).fixedSize()
                    Button { document.removeZoom(segment.id) } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain)
                        .foregroundStyle(Color(Theme.textSecondary)).help("Remove this zoom")
                }
            }
            if !document.zoomTrack.isEmpty { Button("Remove all zooms") { document.clearZooms() } }
            hint((document.pointerTrack?.clicks.isEmpty ?? true) ? "“Zoom on clicks” needs a recording made with CaptureDeck that has clicks in it. “Add here” works on any video." : "The picture eases in and out of each zoom.")
        }
        .disabled(!document.isLoaded)
    }

    // Export

    private var exportSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            StudioCard(title: "Export", symbol: "square.and.arrow.up") {
                if let recording = document.recording {
                    hint(recording.summary)
                    if let warning = recording.warning {
                        Label(warning, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Button { export() } label: { Text(document.isExporting ? "Exporting" : "Export video").fontWeight(.semibold).frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent).tint(Color(Theme.accent)).controlSize(.large).disabled(!document.canExport).help("Choose where to save (⌘E)")
                if document.isLoaded { ExportSummary(document: document) }
            }
            if document.isLoaded {
                StudioCard(title: "Where is it going?", symbol: "paperplane") { ExportPresetGrid(document: document) }
                StudioCard(title: "More choices", symbol: "slider.horizontal.3") {
                    DisclosureGroup("Advanced") {
                        VStack(alignment: .leading, spacing: 8) {
                            Picker("Format", selection: $document.exportFormat) {
                                ForEach(ExportFormat.allCases, id: \.self) { Text($0.fileExtension.uppercased()).tag($0) }
                            }.pickerStyle(.segmented)
                            ExportSettings(document: document, showsSummary: false)
                        }.padding(.top, 6)
                    }.font(.system(size: 12))
                    if document.canReplaceOriginal {
                        Button { confirmReplace() } label: { Label("Replace original…", systemImage: "arrow.triangle.2.circlepath") }
                            .help("Save the edited video over the file you opened. The old file goes to the Trash.")
                    }
                }
            }
        }
    }

    private func confirmReplace() {
        guard let name = document.sourceURL?.lastPathComponent else { return }
        let alert = NSAlert()
        alert.messageText = "Replace \(name) with the edited video?"
        alert.informativeText = "The original goes to the Trash, so you can get it back from there. The edits are then part of the video and can no longer be undone here."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Replace").hasDestructiveAction = true
        if alert.runModal() == .alertSecondButtonReturn { document.replaceOriginal() }
    }
}


/// Looks, spacing, corners, shadow and window bar. Sliders change the picture when let go, so dragging stays smooth.
private struct FramingControls: View {
    @ObservedObject var document: StudioDocument
    @State private var padding = 0.0
    @State private var corners = 0.0

    private var style: BeautifyStyle { document.framing ?? BeautifyStyle.looks[1].style }
    private var chosenLook: String? {
        guard let framing = document.framing else { return "Plain" }
        return BeautifyStyle.looks.first { $0.style.background == framing.background }?.name
    }
    private let ratios: [(String, Double?)] = [("Auto", nil), ("16:9", 16.0 / 9), ("1:1", 1), ("4:3", 4.0 / 3), ("9:16", 9.0 / 16)]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(BeautifyStyle.looks) { look in
                    Button { apply(look) } label: { swatch(look) }.buttonStyle(.plain).help(look.name)
                }
            }
            Group {
                row("Padding", value: $padding, range: 0...200) { change { $0.padding = padding } }
                row("Corners", value: $corners, range: 0...60) { change { $0.cornerRadius = corners } }
                Picker("Shadow", selection: Binding(get: { style.shadow }, set: { value in change { $0.shadow = value } })) {
                    ForEach(BeautifyShadow.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Picker("Window", selection: Binding(get: { style.frame }, set: { value in change { $0.frame = value } })) {
                    ForEach(BeautifyFrame.allCases, id: \.self) { Text($0.family == .none ? "None" : "\($0.family.rawValue) \($0.title)").tag($0) }
                }
                Picker("Shape", selection: Binding(get: { style.aspectRatio }, set: { value in change { $0.aspectRatio = value } })) {
                    ForEach(ratios, id: \.0) { Text($0.0).tag($0.1) }
                }
            }
            .disabled(document.framing == nil).opacity(document.framing == nil ? 0.5 : 1)
            Text(document.framing == nil ? "Pick a look to put the video on a background." : "Applies to the whole video, in the preview and the file.")
                .font(.system(size: 11)).foregroundStyle(Color(Theme.textSecondary))
        }
        .disabled(!document.isLoaded)
        .onAppear(perform: sync)
        .onChange(of: document.framing) { _ in sync() }
    }

    private func sync() { (padding, corners) = (style.padding, style.cornerRadius) }

    private func apply(_ look: BeautifyStyle.Look) {
        document.setFraming(look.name == "Plain" ? nil : look.style)
    }

    private func change(_ edit: (inout BeautifyStyle) -> Void) {
        var next = style
        edit(&next)
        document.setFraming(next)
    }

    private func row(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, commit: @escaping () -> Void) -> some View {
        HStack {
            Text(title).font(.system(size: 12)).frame(width: 56, alignment: .leading)
            Slider(value: value, in: range) { editing in if !editing { commit() } }
            Text("\(Int(value.wrappedValue))").font(.system(size: 11, design: .monospaced)).frame(width: 28, alignment: .trailing)
        }
    }

    private func swatch(_ look: BeautifyStyle.Look) -> some View {
        let on = chosenLook == look.name
        return ZStack {
            RoundedRectangle(cornerRadius: 6).fill(look.swatch.map { LinearGradient(colors: [Color(cgColor: $0.0.cgColor), Color(cgColor: $0.1.cgColor)], startPoint: .topLeading, endPoint: .bottomTrailing) }
                                                    ?? LinearGradient(colors: [Color(Theme.surface)], startPoint: .top, endPoint: .bottom))
            if look.swatch == nil { Image(systemName: "nosign").foregroundStyle(Color(Theme.textSecondary)) }
        }
        .frame(height: 30)
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(on ? Color(Theme.accent) : Color.primary.opacity(0.15), lineWidth: on ? 2 : 1))
    }
}


/// Any speed from a quarter to ten times, set when the slider is let go.
private struct CustomSpeed: View {
    @ObservedObject var document: StudioDocument
    @State private var position = 0.0

    /// The slider is even in ratios: halving and doubling take the same distance.
    private func speed(_ position: Double) -> Double { (pow(2, position) * 20).rounded() / 20 }

    var body: some View {
        HStack(spacing: 8) {
            Text("Custom").font(.system(size: 11)).frame(width: 52, alignment: .leading)
            Slider(value: $position, in: log2(EditTimeline.minimumSpeed)...log2(EditTimeline.maximumSpeed)) { dragging in
                if !dragging { document.setSpeed(speed(position)) }
            }.accessibilityLabel("Custom speed").accessibilityValue(String(format: "%g times", speed(position)))
            Text(String(format: "%g×", speed(position))).font(.system(size: 10, design: .monospaced)).frame(width: 42, alignment: .trailing)
        }
        .disabled(document.activeClip == nil)
        .onAppear { sync() }
        .onChange(of: document.currentSpeed) { _ in sync() }
    }

    private func sync() { position = log2(document.currentSpeed) }
}

private struct VolumeSlider: View {
    let value: Double
    let commit: (Double) -> Void
    @State private var draft = 1.0
    var body: some View {
        HStack {
            Slider(value: $draft, in: 0...2) { editing in if !editing { commit(draft) } }
            Text("\(Int((draft * 100).rounded()))%").font(.system(size: 11, design: .monospaced)).frame(width: 40, alignment: .trailing)
        }
        .onAppear { draft = value }.onChange(of: value) { draft = $0 }
    }
}
