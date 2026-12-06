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

/// Owns the menu bar icon and its menu. The menu is rebuilt whenever a shortcut or the theme changes.
@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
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
    // Made afresh each time the menu is rebuilt: a menu that is already the submenu of an old item cannot be given to a new one.
    private var recentMenu = NSMenu()
    private var recentVideosMenu = NSMenu()
    private var toggleItem: NSMenuItem?
    private var subscription: AnyCancellable?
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
        recentMenu.delegate = self
        recentVideosMenu.delegate = self
        updateIcon()
        // The menu bar turns light or dark with the wallpaper and the system theme; the recording icon has to follow.
        appearanceObservation = statusItem.button?.observe(\.effectiveAppearance) { [weak self] _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.updateIcon() } }
        }
        statusItem.button?.toolTip = "CaptureDeck"
        statusItem.isVisible = store.bool(SettingID.showMenuBarIcon)
        iconVisibility = store.changes.filter { $0 == SettingID.showMenuBarIcon }.sink { [weak self] _ in
            guard let self else { return }
            self.statusItem.isVisible = self.store.bool(SettingID.showMenuBarIcon)
        }
        rebuildMenu()
        recording.onStateChange = { [weak self] in self?.recordingStateChanged() }
        // The blink follows the Settings window as soon as Apply is pressed, also in the middle of a recording.
        blinkChanges = store.changes
            .filter { [SettingID.recMenuBarBlink, SettingID.recBlinkStyle, SettingID.recBlinkSpeed].contains($0) }
            .debounce(for: .milliseconds(50), scheduler: RunLoop.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.updateIcon() } }
        recording.onMenuBarTime = { [weak self] time in self?.showRecordingTime(time) }
        subscription = store.changes
            .filter { $0.hasPrefix("hotkey.") || $0 == SettingID.appearance || $0 == SettingID.recSource || $0 == SettingID.historyEnabled || $0 == SettingID.captureSound }
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.rebuildMenu() } }
    }

    private func applyShortcut(_ shortcut: KeyShortcut?, to item: NSMenuItem) {
        guard let shortcut else { return }
        item.keyEquivalent = shortcut.keyLabel.lowercased()
        var mask: NSEvent.ModifierFlags = []
        if shortcut.modifiers.contains(.command) { mask.insert(.command) }
        if shortcut.modifiers.contains(.option) { mask.insert(.option) }
        if shortcut.modifiers.contains(.control) { mask.insert(.control) }
        if shortcut.modifiers.contains(.shift) { mask.insert(.shift) }
        item.keyEquivalentModifierMask = mask
    }

    /// The titles in the menu now, top to bottom (for tests).
    var menuTitles: [String] { statusItem.menu?.items.map(\.title) ?? [] }

    func rebuildMenu() {
        let menu = NSMenu()
        menu.delegate = self
        recentMenu = NSMenu(); recentMenu.delegate = self
        recentVideosMenu = NSMenu(); recentVideosMenu.delegate = self

        // The app's name and version, as the first line of the menu.
        let about = NSMenuItem(title: AppInfo.nameAndVersion, action: nil, keyEquivalent: "")
        about.isEnabled = false
        menu.addItem(about)
        menu.addItem(.separator())

        // One item per registered capture mode, showing its current shortcut.
        for mode in coordinator.modes {
            let item = NSMenuItem(title: mode.title, action: #selector(capture(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode.id
            applyShortcut(store.shortcut(SettingID.hotkey(mode.id)), to: item)
            menu.addItem(item)
        }
        menu.addItem(.separator())

        addRecordingItems(to: menu)
        menu.addItem(.separator())

        // The editor: open any image, edit what is on the clipboard, or come back to open editors.
        let openImage = NSMenuItem(title: "Open Image in Editor…", action: #selector(openImageInEditor), keyEquivalent: "")
        openImage.target = self
        menu.addItem(openImage)
        let pasteImage = NSMenuItem(title: "Edit Image from Clipboard", action: #selector(editClipboardImage), keyEquivalent: "")
        pasteImage.target = self
        menu.addItem(pasteImage)
        let pinImage = NSMenuItem(title: "Pin Image from Clipboard", action: #selector(pinClipboardImage), keyEquivalent: "")
        pinImage.target = self
        menu.addItem(pinImage)
        let showEditors = NSMenuItem(title: "Show Editor", action: #selector(showOpenEditors), keyEquivalent: "")
        showEditors.target = self
        showEditors.tag = 77
        menu.addItem(showEditors)
        menu.addItem(.separator())

        // The history: the latest few captures to reopen at once, and the whole list in its own window.
        if store.bool(SettingID.historyEnabled) {
            let recent = NSMenuItem(title: "Recent Captures", action: nil, keyEquivalent: "")
            recent.submenu = recentMenu
            menu.addItem(recent)
        }
        let historyItem = NSMenuItem(title: "Capture History…", action: #selector(openHistory), keyEquivalent: "")
        historyItem.target = self
        applyShortcut(store.shortcut(SettingID.historyHotkey), to: historyItem)
        menu.addItem(historyItem)
        let studioItem = NSMenuItem(title: "Studio (Video Editor)…", action: #selector(openStudio), keyEquivalent: "")
        studioItem.target = self
        applyShortcut(store.shortcut(SettingID.studioHotkey), to: studioItem)
        menu.addItem(studioItem)
        let studioOpen = NSMenuItem(title: "Open Video in Studio…", action: #selector(openVideoInStudio), keyEquivalent: "")
        studioOpen.target = self
        menu.addItem(studioOpen)
        let recentVideos = NSMenuItem(title: "Recent Videos", action: nil, keyEquivalent: "")
        recentVideos.submenu = recentVideosMenu
        menu.addItem(recentVideos)
        menu.addItem(.separator())

        let toggle = NSMenuItem(title: "Hide Capture Panel", action: #selector(togglePanel), keyEquivalent: "")
        toggle.target = self
        applyShortcut(store.shortcut(SettingID.togglePanelHotkey), to: toggle)
        toggleItem = toggle
        menu.addItem(toggle)

        let soundItem = NSMenuItem(title: "Capture Sound", action: #selector(toggleCaptureSound(_:)), keyEquivalent: "")
        soundItem.target = self
        soundItem.state = store.bool(SettingID.captureSound) ? .on : .off
        menu.addItem(soundItem)

        let appearanceItem = NSMenuItem(title: "Appearance", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        let current = store.string(SettingID.appearance)
        for option in AppearancePreference.allCases {
            let item = NSMenuItem(title: option.title, action: #selector(selectAppearance(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = option.rawValue
            item.state = option.rawValue == current ? .on : .off
            submenu.addItem(item)
        }
        appearanceItem.submenu = submenu
        menu.addItem(appearanceItem)

        menu.addItem(.separator())
        let settings = NSMenuItem(title: "Settings…", action: #selector(showSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        menu.addItem(NSMenuItem(title: "Quit CaptureDeck", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
    }

    private func addRecordingItems(to menu: NSMenu) {
        func add(_ title: String, _ action: Selector, shortcut: String, source: RecordingSourceKind? = nil) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = source?.rawValue
            applyShortcut(store.shortcut(shortcut), to: item)
            menu.addItem(item)
        }
        switch recording.state {
        case .idle:
            let preferred = store.string(SettingID.recSource)
            for source in RecordingSourceKind.allCases {
                // The Start / stop shortcut belongs to the default source, unless that source has its own.
                let own = SettingID.recordSourceHotkey(source.rawValue)
                add(source.menuTitle, #selector(record(_:)),
                    shortcut: store.shortcut(own) == nil && source.rawValue == preferred ? SettingID.recordHotkey : own, source: source)
            }
            if recording.hasLastRegion { add("Record Last Region", #selector(recordLastRegion), shortcut: SettingID.recordLastRegionHotkey) }
        case .recording, .paused:
            add("Stop Recording", #selector(stopRecording), shortcut: SettingID.recordHotkey)
            add(recording.state == .paused ? "Resume Recording" : "Pause Recording", #selector(pauseRecording), shortcut: SettingID.recordPauseHotkey)
            let again = NSMenuItem(title: "Start Over", action: #selector(restartRecording), keyEquivalent: "")
            again.target = self
            menu.addItem(again)
        case .starting:
            let item = NSMenuItem(title: "Cancel Recording", action: #selector(cancelRecording), keyEquivalent: "")
            item.target = self
            applyShortcut(store.shortcut(SettingID.recordHotkey), to: item)
            menu.addItem(item)
        case .finishing:
            let item = NSMenuItem(title: "Finishing Recording…", action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }
    }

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
        rebuildMenu()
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

    @objc private func record(_ sender: NSMenuItem) {
        guard let source = (sender.representedObject as? String).flatMap(RecordingSourceKind.init(rawValue:)) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [recording] in recording.start(source) }
    }
    @objc private func recordLastRegion() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [recording] in recording.startLastRegion() }
    }
    @objc private func restartRecording() { recording.restart() }
    @objc private func cancelRecording() { recording.cancelStart() }
    @objc private func stopRecording() { recording.stop() }
    @objc private func pauseRecording() { recording.togglePause() }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === recentMenu { fillRecent(); return }
        if menu === recentVideosMenu { fillRecentVideos(); return }
        menu.item(withTag: 77)?.title = editor.hasOpenEditors ? "Show Editor" : "Open Editor"
        toggleItem?.title = panel.isVisible ? "Hide Capture Panel" : "Show Capture Panel"
    }

    /// The latest captures, from the list the history keeps ready (so the menu opens at once).
    private func fillRecent() {
        recentMenu.removeAllItems()
        let entries = history.recent
        if entries.isEmpty {
            let none = NSMenuItem(title: "No captures yet", action: nil, keyEquivalent: "")
            none.isEnabled = false
            recentMenu.addItem(none)
            return
        }
        let format = RelativeDateTimeFormatter()
        format.unitsStyle = .short
        for entry in entries {
            let item = NSMenuItem(title: "\(entry.width)×\(entry.height)  ·  \(format.localizedString(for: entry.date, relativeTo: Date()))",
                                  action: #selector(openRecent(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = entry.id
            item.image = NSImage(systemSymbolName: entry.hasProject ? "pencil.tip.crop.circle" : "photo", accessibilityDescription: nil)
            recentMenu.addItem(item)
        }
    }

    /// The videos last opened or saved in Studio; ones that were moved or deleted are left out.
    private func fillRecentVideos() {
        recentVideosMenu.removeAllItems()
        let videos = StudioController.recentVideos()
        if videos.isEmpty {
            let none = NSMenuItem(title: "No videos yet", action: nil, keyEquivalent: "")
            none.isEnabled = false
            recentVideosMenu.addItem(none)
            return
        }
        let format = RelativeDateTimeFormatter()
        format.unitsStyle = .short
        for video in videos {
            let item = NSMenuItem(title: "\(video.url.deletingPathExtension().lastPathComponent)  ·  \(format.localizedString(for: video.date, relativeTo: Date()))",
                                  action: #selector(openRecentVideo(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = video.url
            item.image = NSImage(systemSymbolName: "film", accessibilityDescription: nil)
            recentVideosMenu.addItem(item)
        }
        recentVideosMenu.addItem(.separator())
        let clear = NSMenuItem(title: "Clear Menu", action: #selector(clearRecentVideos), keyEquivalent: "")
        clear.target = self
        recentVideosMenu.addItem(clear)
    }

    @objc private func openRecentVideo(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        StudioController.shared.show(url: url)
    }

    @objc private func clearRecentVideos() { StudioController.clearRecentVideos() }

    @objc private func openRecent(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID, let entry = history.recent.first(where: { $0.id == id }) else { return }
        history.open(entry)
    }

    @objc private func openHistory() { showHistory() }
    @objc private func openStudio() { StudioController.shared.show() }
    @objc private func openVideoInStudio() { StudioController.shared.showOpenPanel() }
    @objc private func openImageInEditor() { editor.openDocument(nil) }
    @objc private func toggleCaptureSound(_ item: NSMenuItem) {
        store.set(!store.bool(SettingID.captureSound), for: SettingID.captureSound)
        item.state = store.bool(SettingID.captureSound) ? .on : .off
    }
    @objc private func editClipboardImage() { editor.pasteAsNewTab(nil) }
    @objc private func pinClipboardImage() { if !PinBoard.pinClipboard() { NSSound.beep() } }
    @objc private func showOpenEditors() { editor.showEditors() }
    @objc private func showSettings() { openSettings() }
    @objc private func togglePanel() { panel.toggle() }

    @objc private func capture(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        // Let the menu finish closing so it is not part of the screenshot.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [coordinator] in
            coordinator.run(modeID: id)
        }
    }

    @objc private func selectAppearance(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String else { return }
        store.set(raw, for: SettingID.appearance)
    }
}
