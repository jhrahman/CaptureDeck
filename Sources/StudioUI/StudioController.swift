import AVFoundation
import AppKit
import Platform
import RecordingEngine
import StudioEngine
import SwiftUI
import UniformTypeIdentifiers

/// Opens and keeps track of Studio windows. Any number can be open, each editing its own video.
@MainActor
public final class StudioController: NSObject {
    public static let shared = StudioController()
    private var windows: [StudioWindowController] = []

    /// File types Studio can open.
    public static let videoExtensions: Set<String> = ["mov", "mp4", "m4v"]

    public var hasOpenWindows: Bool { !windows.isEmpty }

    /// How Studio sends a saved video to the cloud. The app sets it; Studio itself knows nothing about services.
    public struct Uploader {
        public var isEnabled: () -> Bool
        public var upload: (URL, @escaping @MainActor (String) -> Void) -> Void
        public init(isEnabled: @escaping () -> Bool, upload: @escaping (URL, @escaping @MainActor (String) -> Void) -> Void) { (self.isEnabled, self.upload) = (isEnabled, upload) }
    }
    public static var uploader: Uploader?

    /// The videos opened or saved in Studio lately (newest first), for menus. Reading the list is one small file.
    public static func recentVideos() -> [(url: URL, date: Date)] { RecentVideos(file: StudioProjectStore.standardDirectory.appendingPathComponent("recent.json")).items().map { ($0.url, $0.date) } }
    public static func clearRecentVideos() { RecentVideos(file: StudioProjectStore.standardDirectory.appendingPathComponent("recent.json")).clear() }

    public static func canOpen(_ url: URL) -> Bool { videoExtensions.contains(url.pathExtension.lowercased()) }

    /// Opens a Studio window. With a file it opens that video; without one it shows the empty workspace, where a video can be dropped or the sample tried.
    /// If a Studio window is already empty, it is reused.
    public func show(url: URL? = nil) {
        if let url, let existing = windows.first(where: { $0.document.sourceURL == url }) { existing.bringToFront(); return }
        let target = windows.first { $0.document.phase == .empty } ?? makeWindow()
        if let url { target.document.load(url: url) }
        target.bringToFront()
    }

    /// Always opens a new, empty window (the Dock menu), even when one is already open.
    public func showNewWindow() {
        let target = windows.first { $0.document.phase == .empty } ?? makeWindow()
        target.bringToFront()
    }

    /// Opens the video file copied to the clipboard (in Finder), if there is one. True when it did.
    @discardableResult
    public func showFromPasteboard(_ pasteboard: NSPasteboard = .general) -> Bool {
        let urls = (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        let videos = urls.filter(Self.canOpen)
        for url in videos { show(url: url) }
        return !videos.isEmpty
    }

    /// Opens a fresh recording in its own window. Studio keeps its files until the recording is saved, discarded or kept for later.
    public func show(recording: StudioRecording) {
        let target = makeWindow()
        target.document.load(recording: recording)
        target.bringToFront()
    }

    /// Asks for a video, then opens it.
    public func showOpenPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie]
        panel.allowsMultipleSelection = true
        panel.message = "Choose a video to edit in Studio"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls { show(url: url) }
    }

    private func makeWindow() -> StudioWindowController {
        let controller = StudioWindowController(onClosed: { [weak self] closed in self?.windows.removeAll { $0 === closed } })
        windows.append(controller)
        return controller
    }
}

@MainActor
final class StudioWindowController: NSObject, NSWindowDelegate {
    let document = StudioDocument()
    private var window: NSWindow?
    private var keyMonitor: Any?
    private let onClosed: (StudioWindowController) -> Void
    private static var cascade = NSPoint.zero

    init(onClosed: @escaping (StudioWindowController) -> Void) {
        self.onClosed = onClosed
        super.init()
    }

    func bringToFront() {
        if window == nil { build() }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    private func build() {
        let view = StudioView(document: document, openFile: { [weak self] in self?.openFile() }, export: { [weak self] in self?.export() },
                              reveal: { NSWorkspace.shared.activateFileViewerSelecting([$0]) })
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1240, height: 780), styleMask: [.titled, .closable, .resizable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.title = "Studio"
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.minSize = NSSize(width: 980, height: 640)
        window.setFrameAutosaveName("StudioWindow")
        if !window.setFrameUsingName("StudioWindow") { window.center() }
        Self.cascade = window.cascadeTopLeft(from: Self.cascade)
        window.delegate = self
        document.closeWindow = { [weak self] in self?.closeForSaved() }
        self.window = window
        ActivationPolicyManager.shared.retain(self)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            nonisolated(unsafe) let pressed = event
            let used = MainActor.assumeIsolated { self?.handle(pressed) == true }
            return used ? nil : event
        }
        // A two-finger scroll over a zoomed-in timeline moves along it.
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            nonisolated(unsafe) let scrolled = event
            let used = MainActor.assumeIsolated { self?.scroll(scrolled) == true }
            return used ? nil : event
        }
        titleObserver = document.$title.sink { [weak self] title in self?.window?.title = title }
    }

    private var titleObserver: Any?
    private var scrollMonitor: Any?

    private func scroll(_ event: NSEvent) -> Bool {
        guard let window, event.window === window, document.pointerOverTimeline, document.timelineZoom > 1 else { return false }
        let delta = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY
        let visible = document.visibleSpan
        document.panTimeline(to: visible.start - Double(delta) / Double(max(1, window.frame.width)) * visible.duration)
        return true
    }

    // MARK: Menu bar

    private var menu: NSMenu?
    private var previousMenu: NSMenu?

    func windowDidBecomeKey(_ notification: Notification) {
        if menu == nil { menu = StudioMenu.build(for: self) }
        if NSApp.mainMenu !== menu { previousMenu = NSApp.mainMenu }
        NSApp.mainMenu = menu
    }

    func windowDidResignKey(_ notification: Notification) {
        // Only while another of the app's own windows takes over; a dialog of this window keeps the menu.
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window, window.attachedSheet == nil, NSApp.keyWindow !== window, NSApp.modalWindow == nil, NSApp.mainMenu === self.menu else { return }
            NSApp.mainMenu = self.previousMenu
        }
    }

    @objc func runMenuItem(_ sender: NSMenuItem) { (sender as? StudioMenuItem)?.run?(document) }
    @objc func undo(_ sender: Any?) { document.undo() }
    @objc func redo(_ sender: Any?) { document.redo() }

    // MARK: Keys

    /// Space plays; ← → step a frame (⇧ for a second); S splits; Delete cuts the clip out; I and O trim; ⌘Z undoes; ⌘E exports.
    private func handle(_ event: NSEvent) -> Bool {
        guard let window, event.window === window, window.attachedSheet == nil, window.firstResponder as? NSText == nil else { return false }
        // Held down, \ shows the picture without its colour changes.
        if event.keyCode == 42 { if !event.isARepeat || event.type == .keyUp { document.setComparing(event.type == .keyDown) }; return true }
        guard event.type == .keyDown else { return false }
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if flags == .command {
            switch key {
            case "z": document.undo()
            case "e": export()
            case "o": openFile()
            case "i": if document.isLoaded { StudioMedia.choose(for: document) }
            case "y": document.panel = document.panel == .history ? .edit : .history
            case "v": return StudioController.shared.showFromPasteboard()          // a video copied in Finder
            default: return false
            }
            return true
        }
        if flags == [.command, .shift], key == "z" { document.redo(); return true }
        if flags == .option, event.keyCode == 123 || event.keyCode == 124 { document.moveActivePiece(by: event.keyCode == 123 ? -1 : 1); return true }
        guard flags.isEmpty || flags == .shift else { return false }
        switch event.keyCode {
        case 49: document.togglePlay()                                                              // space
        case 36, 76: if document.cropEditing != nil { document.endCrop() } else { return false }     // return
        case 53:                                                                                    // escape
            if document.cropEditing != nil { document.endCrop(); return true }
            guard document.selectedClip != nil else { return false }
            document.selectedClip = nil
            document.selectedTrack = nil
        case 123: flags == .shift ? document.step(seconds: -1) : document.step(frames: -1)         // left
        case 124: flags == .shift ? document.step(seconds: 1) : document.step(frames: 1)           // right
        case 115: document.seek(toSource: 0)                                                        // home
        case 119: document.seek(toSource: document.timeline.sourceDuration)                         // end
        case 51, 117:
            if document.panel == .text, let picked = document.selectedLabel { document.removeAnnotation(picked) } else { document.deleteSelection() }                                                    // delete, forward delete
        default:
            guard flags.isEmpty else { return false }
            switch key {
            case "s": document.split()
            case "t": document.addText(.title)
            case "c": if document.cropEditing != nil { document.endCrop() } else { document.panel = .picture; document.beginCrop() }
            case "m": document.toggleClipMute()
            case "f": if let held = document.freezeAtPlayhead { document.removeFreeze(held.id) } else { document.addFreeze() }
            case "i": document.setTrim(start: document.playhead)
            case "o": document.setTrim(end: document.playhead)
            case "k": document.pause()
            case "[": document.jumpToMarker(forward: false)
            case "]": document.jumpToMarker(forward: true)
            case "j": document.shuttle(forward: false)
            case "l": document.shuttle(forward: true)
            default: return false
            }
        }
        return true
    }

    // MARK: Actions

    func openFile() {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie]
        panel.message = "Choose a video to edit in Studio"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            StudioController.shared.show(url: url)
            _ = self
        }
    }

    func export() {
        guard let window, document.canExport else { return }
        let panel = NSSavePanel()
        let format = document.exportFormat
        if let type = UTType(filenameExtension: format.fileExtension) { panel.allowedContentTypes = [type] }
        panel.nameFieldStringValue = document.suggestedFileName + "." + format.fileExtension
        // The size can still be changed here, and the dialog shows what the file will be.
        let options = NSHostingView(rootView: ExportSettings(document: document).padding(14).frame(width: 380))
        options.setFrameSize(NSSize(width: 380, height: format == .gif ? 175 : 190))
        panel.accessoryView = options
        if let folder = document.sourceURL?.deletingLastPathComponent(), !document.isDemo { panel.directoryURL = folder }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.document.export(to: url)
        }
    }

    // MARK: Window

    /// Closes without asking: the recording was just saved or thrown away.
    private func closeForSaved() { closingConfirmed = true; window?.close() }

    private var closingConfirmed = false

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if closingConfirmed { return true }
        if document.isUnsavedRecording, !document.isExporting { return askAboutUnsavedRecording() }
        guard document.isExporting else { return true }
        let alert = NSAlert()
        alert.messageText = "Stop the export?"
        alert.informativeText = "The video is still being saved. Closing now cancels it."
        alert.addButton(withTitle: "Keep Exporting")
        alert.addButton(withTitle: "Stop and Close")
        return alert.runModal() == .alertSecondButtonReturn
    }

    /// A fresh recording is never lost by accident: save it, keep it for the next launch, or delete it on purpose.
    private func askAboutUnsavedRecording() -> Bool {
        let alert = NSAlert()
        alert.messageText = "Save this recording?"
        alert.informativeText = "It is not saved yet. If you keep it for later, CaptureDeck offers it again the next time it opens."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Keep for Later")
        alert.addButton(withTitle: "Delete").hasDestructiveAction = true
        switch alert.runModal() {
        case .alertFirstButtonReturn: document.saveRecording(); return false          // the window closes itself once it is saved
        case .alertSecondButtonReturn: document.keepRecordingForLater(); return true
        default: document.discardRecording(); return false                            // closes itself
        }
    }

    func windowWillClose(_ notification: Notification) {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor); self.keyMonitor = nil }
        if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor); self.scrollMonitor = nil }
        titleObserver = nil
        if NSApp.mainMenu === menu { NSApp.mainMenu = previousMenu }
        menu = nil
        document.close()
        ActivationPolicyManager.shared.release(self)
        window?.delegate = nil
        window?.contentView = nil
        window = nil
        onClosed(self)
    }
}
