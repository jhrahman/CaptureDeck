import AppKit
import CaptureEngine
import Combine
import CoreModels
import DesignSystem
import EditorUI
import History
import RecordingUI
import Settings
import StudioUI
import UniformTypeIdentifiers

/// Owns the menu bar icon and the panel that opens under it.
@MainActor
final class StatusItemController: NSObject {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var iconVisibility: AnyCancellable?
    private let coordinator: CaptureCoordinator
    private let recording: RecordingCoordinator
    private let panel: CapturePanelController
    private let store: SettingsStore
    private let editor: EditorStore
    private let history: HistoryController
    private let showHistory: () -> Void
    private let openSettings: () -> Void
    let menu = MenuPanelController()
    private(set) var model: MenuPanelModel?
    private var clock: Task<Void, Never>?
    private var changes: AnyCancellable?
    private var appearanceObservation: NSKeyValueObservation?
    private var blinkChanges: AnyCancellable?
    /// What the icon last showed. AppKit re-announces the button's appearance whenever its image is set, which used to set the image
    /// again, in a loop that kept a CPU core busy. Nothing is touched unless this changes.
    private var shownIconKey: String?
    private let blinkingDot = MenuBarBlinkingDot()

    init(coordinator: CaptureCoordinator, recording: RecordingCoordinator, panel: CapturePanelController, store: SettingsStore, editor: EditorStore, history: HistoryController,
         showHistory: @escaping () -> Void, openSettings: @escaping () -> Void) {
        self.coordinator = coordinator
        self.recording = recording
        self.panel = panel
        self.store = store
        self.editor = editor
        self.history = history
        self.showHistory = showHistory
        self.openSettings = openSettings
        super.init()
        updateIcon()
        // The menu bar turns light or dark with the wallpaper and the system theme; the recording icon has to follow.
        appearanceObservation = statusItem.button?.observe(\.effectiveAppearance) { [weak self] _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.updateIcon() } }
        }
        statusItem.button?.toolTip = "CaptureDeck"
        statusItem.button?.target = self
        statusItem.button?.action = #selector(iconPressed)
        statusItem.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        statusItem.isVisible = store.bool(SettingID.showMenuBarIcon)
        iconVisibility = store.changes.filter { $0 == SettingID.showMenuBarIcon }.sink { [weak self] _ in
            guard let self else { return }
            self.statusItem.isVisible = self.store.bool(SettingID.showMenuBarIcon)
        }
        menu.onClose = { [weak self] in
            self?.statusItem.button?.highlight(false)
            self?.clock?.cancel()
            self?.model = nil
            self?.changes = nil
        }
        recording.onStateChange = { [weak self] in self?.recordingStateChanged() }
        // The blink follows the Settings window as soon as Apply is pressed, also in the middle of a recording.
        blinkChanges = store.changes
            .filter { [SettingID.recMenuBarBlink, SettingID.recBlinkStyle, SettingID.recBlinkSpeed].contains($0) }
            .debounce(for: .milliseconds(50), scheduler: RunLoop.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.updateIcon() } }
        recording.onMenuBarTime = { [weak self] time in self?.showRecordingTime(time) }
    }

    // MARK: The panel

    @objc private func iconPressed() {
        if menu.isOpen { menu.close() } else { openMenu() }
    }

    func openMenu() {
        guard let button = statusItem.button, let window = button.window, let screen = window.screen ?? NSScreen.main else { return }
        let model = makeModel()
        self.model = model
        menu.show(model, below: window.convertToScreen(button.convert(button.bounds, to: nil)), on: screen)
        self.model = model                                       // closing an earlier panel clears it
        // The button un-highlights itself when the press ends, so it is set a turn later.
        DispatchQueue.main.async { [weak self] in if self?.menu.isOpen == true { self?.statusItem.button?.highlight(true) } }
        changes = store.changes.sink { [weak self] _ in DispatchQueue.main.async { MainActor.assumeIsolated { self?.refresh() } } }
        tickWhileRecording()
        // The list of captures is read in the background; show it when it arrives.
        Task { [weak self] in await self?.history.refreshRecent(); self?.refresh() }
    }

    /// The elapsed time in the open panel. It runs only while the panel is open and something is being recorded.
    private func tickWhileRecording() {
        clock?.cancel()
        guard menu.isOpen, recording.isRecordingNow else { return }
        clock = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard let self, self.menu.isOpen, !Task.isCancelled else { return }
                self.model?.recording.elapsed = self.recording.elapsedSeconds
            }
        }
    }

    func makeModel() -> MenuPanelModel {
        let model = MenuPanelModel()
        model.perform = { [weak self] action in self?.perform(action) }
        model.thumbnailURL = { [history] id in history.store.thumbnailURL(id) }
        fill(model)
        return model
    }

    private func refresh() { if let model { fill(model) } }

    private func fill(_ model: MenuPanelModel) {
        model.captures = coordinator.modes.map { .init(id: $0.id, title: $0.title, shortcut: store.shortcut(SettingID.hotkey($0.id))) }
        let phase: MenuPanelModel.Recording.Phase = switch recording.state {
        case .idle: .idle
        case .starting: .starting
        case .recording: .recording
        case .paused: .paused
        case .finishing: .finishing
        }
        model.recording = .init(phase: phase, elapsed: recording.elapsedSeconds, summary: recording.sourceSummary, hasLastRegion: recording.hasLastRegion)
        model.preferredSource = store.string(SettingID.recSource)
        let preferredHotkey = store.shortcut(SettingID.recordSourceHotkey(model.preferredSource))
        model.recordShortcut = preferredHotkey ?? store.shortcut(SettingID.recordHotkey)
        model.studioShortcut = store.shortcut(SettingID.studioHotkey)
        model.historyShortcut = store.shortcut(SettingID.historyHotkey)
        model.panelShortcut = store.shortcut(SettingID.togglePanelHotkey)
        model.historyEnabled = store.bool(SettingID.historyEnabled)
        model.images = history.recent
        model.videos = StudioController.recentVideos().prefix(4).map { .init(url: $0.url, date: $0.date) }
        model.panelVisible = panel.isVisible
        model.soundOn = store.bool(SettingID.captureSound)
        model.appearance = store.string(SettingID.appearance)
        model.hasOpenEditors = editor.hasOpenEditors
    }

    /// Does what a button of the panel asks. Anything that takes a picture waits for the panel to be gone.
    func perform(_ action: MenuPanelModel.Action) {
        switch action {
        case .toggleSound:
            store.set(!store.bool(SettingID.captureSound), for: SettingID.captureSound)
            model?.soundOn = store.bool(SettingID.captureSound)
            return
        case .appearance(let value):
            store.set(value, for: SettingID.appearance)
            model?.appearance = value
            return
        case .togglePanel:
            panel.toggle()
            model?.panelVisible = panel.isVisible
            return
        case .clearVideos:
            StudioController.clearRecentVideos()
            model?.videos = []
            return
        case .pauseResume:
            recording.togglePause()
            return
        default: break
        }
        menu.close()
        switch action {
        case .capture(let id): afterClosing { [coordinator] in coordinator.run(modeID: id) }
        case .record(let source): if let kind = RecordingSourceKind(rawValue: source) { afterClosing { [recording] in recording.start(kind) } }
        case .recordLast: afterClosing { [recording] in recording.startLastRegion() }
        case .stop: recording.stop()
        case .restart: recording.restart()
        case .cancelRecording: recording.cancelStart()
        case .editor: editor.showEditors()                     // opens a blank canvas when none is open
        case .studio: StudioController.shared.show()
        case .history: showHistory()
        case .clipboard: editor.pasteAsNewTab(nil)
        case .pinClipboard: if !PinBoard.pinClipboard() { NSSound.beep() }
        case .open: openFile()
        case .openImage(let id): if let entry = history.recent.first(where: { $0.id == id }) { history.open(entry) }
        case .openVideo(let url): StudioController.shared.show(url: url)
        case .settings: openSettings()
        case .quit: NSApp.terminate(nil)
        case .toggleSound, .appearance, .togglePanel, .clearVideos, .pauseResume: break
        }
    }

    private func afterClosing(_ work: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { MainActor.assumeIsolated { work() } }
    }

    /// One "Open" for both kinds: pictures and projects go to the editor, videos to Studio.
    private func openFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, .movie, .mpeg4Movie, .quickTimeMovie] + [UTType("app.capturedeck.project")].compactMap { $0 }
        panel.allowsMultipleSelection = true
        panel.message = "Choose images to edit, or videos to open in Studio"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK else { return }
        let videos = panel.urls.filter(StudioController.canOpen)
        for video in videos { StudioController.shared.show(url: video) }
        let others = panel.urls.filter { !StudioController.canOpen($0) }
        if !others.isEmpty { editor.open(urls: others) }
    }

    // MARK: The icon

    private func showRecordingTime(_ time: String?) {
        guard let button = statusItem.button else { return }
        let title = time.map { " \($0)" } ?? ""
        // The icon moves within the button as the title changes width, so the blinking dot is put back on it afterwards.
        defer { DispatchQueue.main.async { [blinkingDot] in blinkingDot.place() } }
        guard button.title != title else { return }
        statusItem.length = time == nil ? NSStatusItem.squareLength : NSStatusItem.variableLength
        button.imagePosition = time == nil ? .imageOnly : .imageLeading
        button.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        button.title = title
    }

    /// The menu bar icon shows a red dot while a recording runs, and pause bars while it is paused.
    private func recordingStateChanged() {
        updateIcon()
        refresh()
        tickWhileRecording()
    }

    private func updateIcon() {
        guard let button = statusItem.button else { return }
        let icon: MenuBarIcon = switch recording.state {
        case .recording: .recording
        case .paused: .paused
        case .idle, .starting, .finishing: .idle
        }
        let dark = button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let blinks = icon == .recording && store.bool(SettingID.recMenuBarBlink)
        let key = "\(icon)|\(dark)|\(blinks ? store.string(SettingID.recBlinkStyle) + store.string(SettingID.recBlinkSpeed) : "-")"
        guard key != shownIconKey else { return }
        shownIconKey = key
        if blinks, let base = icon.bundledImage(darkMenuBar: dark) {
            let blink = RecordingBlink(style: BlinkStyle(rawValue: store.string(SettingID.recBlinkStyle)) ?? .smooth,
                                       period: Double(store.string(SettingID.recBlinkSpeed)) ?? 1.4)
            blinkingDot.show(blink, base: base, key: icon.resourceName(darkMenuBar: dark), on: button)
        } else {
            blinkingDot.stop()
            button.image = icon.image(darkMenuBar: dark)
        }
    }

}
