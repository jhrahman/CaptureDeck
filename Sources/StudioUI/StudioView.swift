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
            if document.isLoaded, !tipsDismissed { tips }
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    stage
                    transport
                }
                Divider()
                StudioInspector(document: document, export: export, reveal: reveal)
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
            guard !document.isUnsavedRecording, let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in document.load(url: url) }
            }
            return true
        }
        .onAppear { if document.phase == .empty { /* the empty state offers the choices */ } }
    }

    /// Shown once, until dismissed: the few keys that do most of the work.
    private var tips: some View {
        HStack(spacing: 10) {
            Image(systemName: "lightbulb").foregroundStyle(Color(Theme.accent))
            Text("Drag the yellow handles to trim  ·  **S** splits at the playhead  ·  **Delete** cuts a clip out  ·  **⌘Z** undoes")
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
            Button { openFile() } label: { Label("Open Video…", systemImage: "folder") }.help("Open a video to edit (⌘O)")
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
                .disabled(!document.canUndo).help("Undo (⌘Z)").accessibilityLabel("Undo")
            Button { document.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                .disabled(!document.canRedo).help("Redo (⇧⌘Z)").accessibilityLabel("Redo")
            if document.isUnsavedRecording {
                Button("Delete", role: .destructive) { confirmDiscard() }.help("Delete this recording")
                Button { export() } label: { Text("Save As…") }.disabled(!document.canExport).help("Choose where to save (⌘E)")
                Button { document.saveRecording() } label: { Text("Save").fontWeight(.semibold) }
                    .buttonStyle(.borderedProminent).tint(Color(Theme.accent)).disabled(!document.canExport).help("Save into your recordings folder")
            } else {
                Button { export() } label: { Text("Export…").fontWeight(.semibold) }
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
            case .loading: ProgressView("Opening…").controlSize(.regular)
            case .failed(let why): failure(why)
            case .ready:
                if document.mapping.pieces.isEmpty {
                    message("Everything is cut out", "Press ⌘Z to bring it back, or click a hatched stretch on the timeline.", symbol: "scissors")
                } else {
                    StudioPlayerView(player: document.player)
                        .contentShape(Rectangle())
                        .onTapGesture { document.togglePlay() }
                        .overlay(alignment: .topTrailing) { if document.isUpdating { ProgressView().controlSize(.small).padding(10) } }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "film.stack").font(.system(size: 44, weight: .light)).foregroundStyle(Color(Theme.textSecondary))
            Text("Edit a screen recording").font(.system(size: 20, weight: .semibold))
            Text("Drop a video here, or open one. Cut out the slow parts, speed things up and export it, all on your Mac.")
                .font(.system(size: 13)).foregroundStyle(Color(Theme.textSecondary)).multilineTextAlignment(.center).frame(maxWidth: 380)
            HStack(spacing: 10) {
                Button { openFile() } label: { Text("Open Video…").frame(minWidth: 110) }.buttonStyle(.borderedProminent).tint(Color(Theme.accent)).controlSize(.large)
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
                HStack { Button("Open Another…") { openFile() }; Button("Try the sample") { document.loadDemo() } }.padding(.bottom, 40)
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
            .overlay { Text("Drop to open").font(.system(size: 18, weight: .semibold)) }
    }

    // MARK: Transport

    private var transport: some View {
        HStack(spacing: 14) {
            Button { document.step(frames: -1) } label: { Image(systemName: "backward.frame.fill") }.help("Back one frame (←)").accessibilityLabel("Back one frame")
            Button { document.togglePlay() } label: { Image(systemName: document.isPlaying ? "pause.fill" : "play.fill").frame(width: 18) }
                .keyboardShortcut(.space, modifiers: []).help("Play or pause (Space)").accessibilityLabel(document.isPlaying ? "Pause" : "Play")
            Button { document.step(frames: 1) } label: { Image(systemName: "forward.frame.fill") }.help("Forward one frame (→)").accessibilityLabel("Forward one frame")
            Spacer()
            Text("\(Timecode.precise(document.editedPlayhead)) / \(Timecode.precise(document.editedDuration))")
                .font(.system(size: 12, design: .monospaced)).foregroundStyle(Color(Theme.textSecondary))
            if document.isLoaded, abs(document.editedDuration - document.timeline.sourceDuration) > 0.05 {
                Text("was \(Timecode.precise(document.timeline.sourceDuration))").font(.system(size: 11)).foregroundStyle(Color(Theme.textSecondary))
            }
        }
        .buttonStyle(.borderless).disabled(!document.isLoaded)
        .padding(.horizontal, 14).padding(.vertical, 8).background(Color(Theme.surface))
    }
}

// MARK: - Inspector

struct StudioInspector: View {
    @ObservedObject var document: StudioDocument
    var export: () -> Void
    var reveal: (URL) -> Void
    @State private var uploadStatus: String?

    private let speeds: [Double] = [0.25, 0.5, 1, 1.5, 2, 4, 8]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                clipSection
                trimSection
                backgroundSection
                if document.pointerTrack != nil { pointerSection }
                if document.hasWebcam { webcamSection }
                zoomSection
                labelsSection
                captionsSection
                audioSection
                exportSection
            }
            .padding(14)
        }
        .background(Color(Theme.surface))
    }

    private func card<Content: View>(_ title: String, symbol: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color(Theme.textSecondary))
            content()
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(Theme.raisedPanel)))
    }

    // Clip

    private var clipSection: some View {
        card("Clip", symbol: "scissors") {
            if let clip = document.selectedClip ?? document.timeline.clip(at: document.playhead), document.isLoaded {
                Text("\(Timecode.precise(clip.start)) to \(Timecode.precise(clip.end))  ·  \(String(format: "%.1f", clip.duration)) s")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Color(Theme.textPrimary))
                Text(document.selectedClip == nil ? "Showing the clip under the playhead. Click a clip on the timeline to pick it." : "Picked clip")
                    .font(.system(size: 11)).foregroundStyle(Color(Theme.textSecondary))
            } else {
                Text(document.isLoaded ? "The playhead is in a part that was cut out." : "Open a video to start.")
                    .font(.system(size: 12)).foregroundStyle(Color(Theme.textSecondary))
            }
            HStack {
                if let held = document.freezeAtPlayhead {
                    Button { document.removeFreeze(held.id) } label: { Label("Unfreeze", systemImage: "snowflake") }.help("Remove the held picture at the playhead")
                } else {
                    Button { document.addFreeze() } label: { Label("Freeze", systemImage: "snowflake") }.help("Hold this picture for two seconds (F)")
                }
                Button { document.split() } label: { Label("Split", systemImage: "scissors") }.help("Split at the playhead (S)")
                Button(role: .destructive) { document.deleteSelection() } label: { Label("Delete", systemImage: "trash") }.help("Cut this clip out (Delete)")
            }.disabled(!document.isLoaded)
            Text("Speed").font(.system(size: 11, weight: .medium)).foregroundStyle(Color(Theme.textSecondary))
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(speeds, id: \.self) { value in
                    let on = abs(document.currentSpeed - value) < 0.001
                    Button { document.setSpeed(value) } label: {
                        Text(value == value.rounded() ? "\(Int(value))×" : String(format: "%g×", value)).font(.system(size: 12, weight: .medium)).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered).tint(on ? Color(Theme.accent) : nil)
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(on ? Color(Theme.accent) : .clear, lineWidth: 1.5))
                }
            }.disabled(!document.isLoaded)
            Text(document.selectedClip == nil ? "Applies to the whole video until you pick a clip." : "Applies to the picked clip.")
                .font(.system(size: 11)).foregroundStyle(Color(Theme.textSecondary))
        }
    }

    // Trim

    private var trimSection: some View {
        card("Trim", symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right") {
            HStack {
                Button { document.setTrim(start: document.playhead) } label: { Text("Start here") }.help("Start the video at the playhead (I)")
                Button { document.setTrim(end: document.playhead) } label: { Text("End here") }.help("End the video at the playhead (O)")
            }.disabled(!document.isLoaded)
            HStack {
                Button("Reset trim") { document.resetTrim() }.disabled(!document.isLoaded || document.timeline.trim == TimeSpan(0, document.timeline.sourceDuration))
                Button("Reset all edits") { document.resetAllEdits() }.disabled(!document.hasEdits)
            }
            Text("Or drag the yellow handles on the timeline.").font(.system(size: 11)).foregroundStyle(Color(Theme.textSecondary))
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

    private var audioSection: some View {
        card("Sound", symbol: "waveform") {
            HStack {
                Text("Video").font(.system(size: 12)).frame(width: 48, alignment: .leading)
                VolumeSlider(value: document.audio.originalVolume) { document.setOriginalVolume($0) }
            }
            if let music = document.audio.musicURL {
                HStack {
                    Text("Music").font(.system(size: 12)).frame(width: 48, alignment: .leading)
                    VolumeSlider(value: document.audio.musicVolume) { document.setMusicVolume($0) }
                    Button { document.setMusic(nil) } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(Color(Theme.textSecondary)).help("Remove the music")
                }
                Text(music.lastPathComponent).font(.system(size: 11)).foregroundStyle(Color(Theme.textSecondary)).lineLimit(1).truncationMode(.middle)
            } else {
                Button { chooseMusic() } label: { Label("Add music or voice-over…", systemImage: "music.note") }
            }
            Text("Music starts with the video and stops when either ends.").font(.system(size: 11)).foregroundStyle(Color(Theme.textSecondary))
        }
        .disabled(!document.isLoaded)
    }

    private func chooseMusic() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.message = "Choose a music or voice-over file"
        if panel.runModal() == .OK, let url = panel.url { document.setMusic(url) }
    }

    // Captions

    private var captionsSection: some View {
        card("Captions", symbol: "captions.bubble") {
            HStack {
                Button { document.generateCaptions() } label: { Label(document.isTranscribing ? "Listening…" : "Make captions", systemImage: "waveform") }
                    .disabled(document.isTranscribing).help("Writes down what is said, on this Mac")
                Button("Open .srt…") { openSRT() }
            }
            if document.isTranscribing { ProgressView().controlSize(.small) }
            if let message = document.captionMessage { Text(message).font(.system(size: 11)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            if !document.captions.isEmpty {
                Toggle("Show on the video", isOn: Binding(get: { document.showsCaptions }, set: { document.setShowsCaptions($0) }))
                ForEach(document.captions) { caption in
                    HStack(spacing: 6) {
                        Button(Timecode.precise(caption.span.start)) { document.seek(toSource: caption.span.start) }.buttonStyle(.link).font(.system(size: 10, design: .monospaced))
                        CaptionField(text: caption.text) { document.setCaptionText($0, for: caption.id) }
                        Button { document.removeCaption(caption.id) } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain)
                            .foregroundStyle(Color(Theme.textSecondary))
                    }
                }
                HStack {
                    Button("Save .srt…") { saveSRT() }
                    Button("Remove all") { document.clearCaptions() }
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
        panel.allowedContentTypes = [UTType(filenameExtension: "srt") ?? .plainText]
        if panel.runModal() == .OK, let url = panel.url { document.importSRT(from: url) }
    }

    // Labels

    private var labelsSection: some View {
        card("Labels and boxes", symbol: "text.bubble") {
            HStack {
                Button { document.addAnnotation(.text) } label: { Label("Add text", systemImage: "textformat") }
                Button { document.addAnnotation(.box) } label: { Label("Add box", systemImage: "rectangle.dashed") }
            }.help("Shows for three seconds from the playhead")
            ForEach(document.annotations) { item in AnnotationRow(document: document, item: item) }
            Text(document.annotations.isEmpty ? "Point out what matters: a label or a box that shows for a while." : "They zoom with the picture and follow your cuts.")
                .font(.system(size: 11)).foregroundStyle(Color(Theme.textSecondary))
        }
        .disabled(!document.isLoaded)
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
            Text(document.zoomTrack.isEmpty ? "Zooms ease in and out by themselves." : "The picture eases in and out of each zoom.")
                .font(.system(size: 11)).foregroundStyle(Color(Theme.textSecondary))
        }
        .disabled(!document.isLoaded)
    }

    // Export

    private var exportSection: some View {
        card("Export", symbol: "square.and.arrow.up") {
            Picker("Format", selection: $document.exportFormat) {
                ForEach(ExportFormat.allCases, id: \.self) { Text($0.fileExtension.uppercased()).tag($0) }
            }.pickerStyle(.segmented).labelsHidden()
            if document.exportFormat != .gif {
                Picker("Quality", selection: $document.exportQuality) {
                    ForEach(StudioQuality.allCases, id: \.self) { Text($0.title).tag($0) }
                }.labelsHidden()
                Picker("Size", selection: $document.exportScale) {
                    ForEach(StudioScale.allCases, id: \.self) { Text($0.title).tag($0) }
                }.labelsHidden()
            } else {
                HStack {
                    Picker("Frame rate", selection: $document.gifOptions.frameRate) {
                        ForEach([8, 10, 12, 15, 20, 25], id: \.self) { Text("\($0) fps").tag($0) }
                    }
                    Picker("Width", selection: $document.gifOptions.maximumWidth) {
                        ForEach([480, 640, 960, 1280, 1920], id: \.self) { Text("\($0) px").tag($0) }
                    }
                }
                Text("GIFs are best for clips under a minute.").font(.system(size: 11)).foregroundStyle(Color(Theme.textSecondary))
            }
            if let recording = document.recording {
                Text(recording.summary).font(.system(size: 11)).foregroundStyle(Color(Theme.textSecondary))
                if let warning = recording.warning {
                    Label(warning, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let bytes = document.estimatedExportBytes {
                Text((document.estimateIsExact ? "File size: " : "File size: about ") + FileSizeText.text(bytes))
                    .font(.system(size: 11)).foregroundStyle(Color(Theme.textSecondary))
            }
            if document.isLoaded {
                Text("Result: \(Timecode.precise(document.editedDuration))" + (document.hasEdits ? " (from \(Timecode.precise(document.timeline.sourceDuration)))" : ""))
                    .font(.system(size: 11)).foregroundStyle(Color(Theme.textSecondary))
            }
            switch document.exportState {
            case .idle:
                Button { export() } label: { Text("Export…").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).tint(Color(Theme.accent)).disabled(!document.canExport)
            case .working(let value):
                ProgressView(value: value) { Text("Exporting…").font(.system(size: 11)) }
                Button("Cancel") { document.cancelExport() }
            case .done(let url, let bytes):
                Label("Saved, \(FileSizeText.text(bytes))", systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.system(size: 12))
                HStack {
                    Button("Show in Finder") { reveal(url) }
                    Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects([url as NSURL]) }.help("Copy the file, to paste into a chat, an email or a folder")
                    Button("Done") { document.dismissExportResult() }
                }
                if let uploader = StudioController.uploader, uploader.isEnabled() {
                    HStack {
                        Button { uploader.upload(url) { uploadStatus = $0 } } label: { Label("Upload", systemImage: "icloud.and.arrow.up") }
                        if let uploadStatus { Text(uploadStatus).font(.system(size: 11)).foregroundStyle(Color(Theme.textSecondary)) }
                    }
                }
            case .failed(let why):
                Label(why, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
                Button("Try again") { document.dismissExportResult() }
            }
        }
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


private struct AnnotationRow: View {
    @ObservedObject var document: StudioDocument
    let item: StudioAnnotation
    @State private var x = 0.0
    @State private var y = 0.0
    @State private var size = 0.0
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: item.kind == .text ? "textformat" : (item.kind == .box ? "rectangle.dashed" : "scribble.variable")).frame(width: 16)
                if item.kind == .text {
                    TextField("Text", text: $text).textFieldStyle(.roundedBorder).onSubmit { save { $0.text = text } }
                } else {
                    Text(item.kind.title).font(.system(size: 12, weight: .medium))
                }
                Spacer()
                Button { document.removeAnnotation(item.id) } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain)
                    .foregroundStyle(Color(Theme.textSecondary)).help("Remove")
            }
            HStack(spacing: 6) {
                Button("\(Timecode.precise(item.span.start))") { document.seek(toSource: item.span.start) }.buttonStyle(.link).font(.system(size: 11, design: .monospaced))
                Text("to").font(.system(size: 11)).foregroundStyle(Color(Theme.textSecondary))
                Button("\(Timecode.precise(item.span.end))") { document.seek(toSource: item.span.end) }.buttonStyle(.link).font(.system(size: 11, design: .monospaced))
                Spacer()
                Button("Start here") { save { $0.span = TimeSpan(min(document.playhead, $0.span.end - 0.5), $0.span.end) } }.font(.system(size: 11))
                Button("End here") { save { $0.span = TimeSpan($0.span.start, max(document.playhead, $0.span.start + 0.5)) } }.font(.system(size: 11))
            }
            if item.kind != .stroke {                                             // a drawing keeps the place it was drawn
                slider("Across", $x, 0...1) { $0.x = x }
                slider("Down", $y, 0...1) { $0.y = y }
            }
            slider(item.kind == .stroke ? "Pen" : "Size", $size, item.kind == .text ? 0.02...0.15 : (item.kind == .stroke ? 0.002...0.02 : 0.05...0.8)) { $0.size = size }
        }
        .padding(8).background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
        .onAppear { (x, y, size, text) = (item.x, item.y, item.size, item.text) }
        .onChange(of: item) { new in (x, y, size, text) = (new.x, new.y, new.size, new.text) }
    }

    private func save(_ edit: (inout StudioAnnotation) -> Void) {
        var next = item
        edit(&next)
        next.x = min(max(next.x, 0), 1); next.y = min(max(next.y, 0), 1)
        document.updateAnnotation(next)
    }

    private func slider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, commit: @escaping (inout StudioAnnotation) -> Void) -> some View {
        HStack {
            Text(title).font(.system(size: 11)).frame(width: 46, alignment: .leading)
            Slider(value: value, in: range) { editing in if !editing { save(commit) } }
        }
    }
}


private struct CaptionField: View {
    let text: String
    let commit: (String) -> Void
    @State private var draft = ""
    var body: some View {
        TextField("", text: $draft).textFieldStyle(.roundedBorder).font(.system(size: 11))
            .onAppear { draft = text }.onChange(of: text) { draft = $0 }.onSubmit { commit(draft) }
    }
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
