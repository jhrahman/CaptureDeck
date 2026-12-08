import AppKit
import CaptureEngine
import Combine
import CoreModels
import DesignSystem
import EditorUI
import History
import Platform
import Settings
import SettingsUI
import StudioUI
import SwiftUI
import Updates

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let appearance = AppearanceController()
    private var store: SettingsStore!
    private var coordinator: CaptureCoordinator!
    private var recording: RecordingCoordinator!
    private var hotkeys: HotkeyBindings!
    private var panel: CapturePanelController!
    private var editor: EditorStore!
    private var history: HistoryController!
    private var historyWindow: HistoryWindowController!
    private var settingsWindow: SettingsWindowController!
    private var updates: UpdateController?
    private var cloud: CloudUploadService!
    private var statusItem: StatusItemController!
    private var subscriptions = Set<AnyCancellable>()

    /// Double-clicking a picture or an editable project (.deck) in Finder, or dropping one on the app, opens it in the editor.
    func application(_ application: NSApplication, open urls: [URL]) {
        let links = urls.filter { $0.scheme?.lowercased() == URLCommand.scheme }
        for link in links { handle(link) }
        let urls = urls.filter { !links.contains($0) }
        // Videos open in Studio; pictures and projects open in the editor, as before.
        let videos = urls.filter(StudioController.canOpen)
        for video in videos { StudioController.shared.show(url: video) }
        let others = urls.filter { !StudioController.canOpen($0) }
        if !others.isEmpty { editor.open(urls: others) }
    }

    /// A capturedeck:// link. Only when the setting allows it, and only the documented commands.
    private func handle(_ link: URL) {
        guard store.bool(SettingID.allowLinks), let command = URLCommand.parse(link) else { return }
        switch command {
        case .capture(let mode): coordinator.run(modeID: mode)
        case .recordToggle: recording.toggle()
        case .record(let source): if let kind = RecordingSourceKind(rawValue: source) { recording.start(kind) }
        case .open(let url):
            if StudioController.canOpen(url) { StudioController.shared.show(url: url) } else { editor.open(urls: [url]) }
        case .history: historyWindow.show()
        case .studio: StudioController.shared.showNewWindow()
        case .settings: settingsWindow.show()
        }
    }

    /// Opening CaptureDeck again (from Applications or Spotlight) while it runs: with the menu bar icon hidden this is the way back to Settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !store.bool(SettingID.showMenuBarIcon) { settingsWindow.show() }
        return true
    }

    /// The Dock menu, shown while a window keeps the Dock icon up.
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        let studio = NSMenuItem(title: "New Studio Window", action: #selector(newStudioWindow), keyEquivalent: "")
        studio.target = self
        menu.addItem(studio)
        let history = NSMenuItem(title: "Capture History", action: #selector(showHistoryFromDock), keyEquivalent: "")
        history.target = self
        menu.addItem(history)
        return menu
    }

    @objc private func newStudioWindow() { StudioController.shared.showNewWindow() }
    @objc private func showHistoryFromDock() { historyWindow.show() }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Composition root. Capture modes are registered here; hotkeys, menu items, panel buttons and
        // their settings are all generated from this list.
        let lastCapture = LastCaptureStore()
        let overlay = RegionSelector(style: OverlayStyle(accent: Theme.accent)) { [weak self] in self?.overlayOptions() ?? OverlayOptions() }
        let modes: [any CaptureMode] = [
            FullScreenCaptureMode(),
            AllDisplaysCaptureMode(),
            RegionCaptureMode(selector: overlay),
            ActiveWindowCaptureMode(selector: overlay),
            ScrollingCaptureMode(selector: overlay),
            WindowObjectCaptureMode(selector: overlay),
            FreehandCaptureMode(selector: overlay),
            FixedSizeCaptureMode(
                presets: { [weak self] in FixedSizeText.parseList(self?.store.string(SettingID.fixedPresets) ?? "") },
                selector: overlay),
            RepeatLastCaptureMode(store: lastCapture),
            TextCaptureMode(selector: overlay),
        ]

        store = SettingsStore(registry: AppSettings.registry(modes: modes))
        coordinator = CaptureCoordinator(modes: modes, lastCapture: lastCapture, store: store)
        cloud = CloudUploadService(store: store)
        coordinator.cloud = cloud
        StudioController.uploader = .init(isEnabled: { [cloud] in cloud?.isEnabled ?? false },
                                          upload: { [cloud] url, status in cloud?.upload(file: url, status: { text in Task { @MainActor in status(text) } }) })
        coordinator.textDelivery = TextCaptureDelivery(store: store)
        recording = RecordingCoordinator(store: store, selector: overlay)
        recording.isScreenshotRunning = { [weak coordinator] in coordinator?.isCapturing ?? false }
        // Updates: needs the editor and recording to know when nothing would be lost by restarting, so it is made after them.
        settingsWindow = SettingsWindowController(store: store, customControls: [
            "updates": { [weak self] in self?.updates?.settingsRow() ?? AnyView(EmptyView()) },
            "cloudCredentials": { [weak self] in self.map { AnyView(CloudCredentialsView(store: $0.store)) } ?? AnyView(EmptyView()) },
        ])
        editor = EditorStore(settings: store)
        updates = UpdateController(store: store, canRestartNow: { [weak self] in
            guard let self else { return false }
            // Idle: no recording, no open editor, no capture under way, and Settings is not open.
            return self.recording?.isActive != true && self.coordinator?.isCapturing != true && !self.editor.hasOpenEditors
                && self.settingsWindow?.isVisible != true
        })
        editor.openSettings = { [weak self] in self?.settingsWindow.show() }
        history = HistoryController(settings: store, editor: editor)
        history.cloud = cloud
        historyWindow = HistoryWindowController(controller: history)
        coordinator.recordHistory = { [history] image in history?.record(image) }
        editor.documentWillClose = { [history] document in history?.documentWillClose(document) }
        history.start()

        appearance.set(AppearancePreference(rawValue: store.string(SettingID.appearance)) ?? .system)
        store.changes.filter { $0 == SettingID.appearance }.sink { [weak self] _ in
            guard let self else { return }
            self.appearance.set(AppearancePreference(rawValue: self.store.string(SettingID.appearance)) ?? .system)
        }.store(in: &subscriptions)

        panel = CapturePanelController(
            modes: modes, store: store,
            extras: { [weak self] in
                guard let self, self.store.bool(SettingID.panelEditorButtons) else { return [] }
                return [PanelExtra(id: "openImage", symbol: "folder", title: "Open Image in Editor") { self.editor.openDocument(nil) },
                 PanelExtra(id: "clipboard", symbol: "doc.on.clipboard", title: "Edit Image from Clipboard") { self.editor.pasteAsNewTab(nil) }]
            },
            recordButton: { [weak self] in
                PanelExtra(id: "record", symbol: "record.circle", title: "Record Screen") { self?.recording.toggle() }
            },
            onDropImages: { [weak self] urls in self?.editor.openImages(at: urls) }
        ) { [coordinator] id in coordinator?.run(modeID: id) }
        coordinator.beforeCapture = { [weak self, panel, editor] in self?.statusItem?.menu.close(); await panel?.suspend(); await editor?.suspendWindows() }
        coordinator.afterCapture = { [panel, editor, recording] in
            if recording?.isActive != true { panel?.resume() }        // it must not reappear in a running recording
            editor?.resumeWindows()
        }
        recording.beforeRecording = { [weak self, panel] in self?.statusItem?.menu.close(); await panel?.suspend() }
        recording.afterRecording = { [panel] in panel?.resume() }
        coordinator.openInEditor = { [editor] image in editor?.open(image: image) }

        statusItem = StatusItemController(coordinator: coordinator, recording: recording, panel: panel, store: store, editor: editor, history: history,
                                          showHistory: { [weak self] in self?.historyWindow.show() }) { [weak self] in
            self?.settingsWindow.show()
        }

        hotkeys = HotkeyBindings(store: store)
        for mode in modes {
            hotkeys.bind(settingID: SettingID.hotkey(mode.id)) { [coordinator] in coordinator?.run(modeID: mode.id) }
        }
        hotkeys.bind(settingID: SettingID.recordHotkey) { [recording] in recording?.toggle() }
        hotkeys.bind(settingID: SettingID.recordPauseHotkey) { [recording] in recording?.togglePause() }
        hotkeys.bind(settingID: SettingID.recordMarkHotkey) { [recording] in recording?.mark(.marker) }
        hotkeys.bind(settingID: SettingID.recordDrawHotkey) { [recording] in recording?.toggleDrawing() }
        hotkeys.bind(settingID: SettingID.recordZoomHotkey) { [recording] in recording?.mark(.zoom) }
        hotkeys.bind(settingID: SettingID.recordSnapshotHotkey) { [recording, coordinator] in
            if recording?.isRecordingNow == true { coordinator?.run(modeID: "fullScreen") } else { NSSound.beep() }
        }
        for source in RecordingSourceKind.allCases {
            hotkeys.bind(settingID: SettingID.recordSourceHotkey(source.rawValue)) { [recording] in recording?.start(source) }
        }
        hotkeys.bind(settingID: SettingID.recordLastRegionHotkey) { [recording] in recording?.startLastRegion() }
        recording.setEscapeHandler = { [hotkeys] action in
            hotkeys?.setTemporary(KeyShortcut(keyCode: 53, modifiers: [], keyLabel: "Esc"), name: "recording.cancelCountdown", action: action)
        }
        hotkeys.bind(settingID: SettingID.togglePanelHotkey) { [panel] in panel?.toggle() }
        hotkeys.bind(settingID: SettingID.historyHotkey) { [historyWindow] in historyWindow?.show() }
        hotkeys.bind(settingID: SettingID.studioHotkey) { StudioController.shared.show() }
        hotkeys.start()

        updates?.start()
        panel.showAtLaunch(minimized: store.bool(SettingID.startMinimized))
        recording.recoverUnsaved()

        syncLoginItem()
        store.changes.filter { $0 == SettingID.launchAtLogin }.sink { [weak self] _ in self?.applyLoginItem() }.store(in: &subscriptions)
        // Applying a new capture sound plays it once, so you hear what you chose.
        store.changes.filter { $0 == SettingID.soundName }.sink { [weak self] _ in
            guard let self else { return }
            NSSound(named: NSSound.Name(self.store.string(SettingID.soundName)))?.play()
        }.store(in: &subscriptions)
    }

    /// A running recording is closed properly before quitting, never cut off.
    func applicationWillTerminate(_ notification: Notification) { updates?.willTerminate() }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard recording?.isActive == true else { return .terminateNow }
        Task {
            await recording.finishForQuit()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    // MARK: Launch at login

    private var changingLoginItem = false

    /// The Settings window should show what macOS really has (the user can also change it in System Settings).
    private func syncLoginItem() {
        let status = LoginItem.status
        changingLoginItem = true
        store.set(status == .enabled || status == .requiresApproval, for: SettingID.launchAtLogin)
        changingLoginItem = false
        store.setNote(LoginItem.explanation(for: status), for: SettingID.launchAtLogin)
    }

    private func applyLoginItem() {
        guard !changingLoginItem else { return }
        do {
            try LoginItem.setEnabled(store.bool(SettingID.launchAtLogin))
            store.setNote(LoginItem.explanation(for: LoginItem.status), for: SettingID.launchAtLogin)
        } catch {
            // Put the switch back to what macOS really has, and say why.
            let actual = LoginItem.status
            changingLoginItem = true
            store.set(actual == .enabled || actual == .requiresApproval, for: SettingID.launchAtLogin)
            changingLoginItem = false
            store.setNote("macOS did not allow this: \(error.localizedDescription)", for: SettingID.launchAtLogin)
        }
    }

    /// Selection overlay behavior from Settings, read each time an overlay opens.
    private func overlayOptions() -> OverlayOptions {
        guard let store else { return OverlayOptions() }
        return OverlayOptions(
            dimAlpha: CGFloat(store.double(SettingID.dimLevel)),
            showMagnifier: store.bool(SettingID.magnifier),
            magnifierZoom: Int(store.string(SettingID.magnifierZoom)) ?? 8,
            lastFixedSize: FixedSizeText.parse(store.string(SettingID.fixedSizeLast)),
            onFixedSizeChanged: { [weak store] size in store?.set(FixedSizeText.format(size), for: SettingID.fixedSizeLast) },
            adjustsSelection: store.bool(SettingID.adjustSelection),
            lastRegion: FixedSizeText.parseRect(store.string(SettingID.lastRegion)),
            onRegionChosen: { [weak store] rect in store?.set(FixedSizeText.formatRect(rect), for: SettingID.lastRegion) })
    }
}
