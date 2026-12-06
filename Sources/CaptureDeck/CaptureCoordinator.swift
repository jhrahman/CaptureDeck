import AppKit
import CaptureEngine
import Cloud
import CoreModels
import EditorUI
import Platform
import Settings

/// The capture options in effect for one capture, read from the Settings store at that moment
/// (so changes made in Settings apply to the very next capture).
struct CaptureSettings {
    var autoCopyToClipboard: Bool
    var includeCursor: Bool
    var labelDisplays: Bool
    var delaySeconds: Int
    var scrollSpeed: ScrollSpeed
    var openEditor: Bool
    var autoSave: Bool
    var saveFolder: URL
    var fileTemplate: String
    var format: ImageFileFormat
    var jpegQuality: Double
    var playSound: Bool
    var soundName: String

    @MainActor
    init(store: SettingsStore) {
        autoCopyToClipboard = store.bool(SettingID.autoCopy)
        includeCursor = store.bool(SettingID.includeCursor)
        labelDisplays = store.bool(SettingID.labelDisplays)
        delaySeconds = store.int(SettingID.delaySeconds)
        scrollSpeed = ScrollSpeed(rawValue: store.string(SettingID.scrollSpeed)) ?? .medium
        openEditor = store.bool(SettingID.openEditor)
        autoSave = store.bool(SettingID.autoSave)
        let folder = store.string(SettingID.saveFolder)
        saveFolder = URL(fileURLWithPath: (folder as NSString).expandingTildeInPath, isDirectory: true)
        let template = store.string(SettingID.fileTemplate)
        fileTemplate = template.isEmpty ? FilenameTemplate.defaultTemplate : template
        format = ImageFileFormat(rawValue: store.string(SettingID.format)) ?? .png
        jpegQuality = store.double(SettingID.jpegQuality)
        playSound = store.bool(SettingID.captureSound)
        soundName = store.string(SettingID.soundName)
    }
}

/// Runs a capture mode end to end: permission check -> capture -> output steps.
/// Capture logic lives in CaptureEngine; this only orchestrates and talks to the user.
@MainActor
final class CaptureCoordinator {
    let modes: [any CaptureMode]
    private let grabber: any ScreenGrabber
    private let clipboard: ClipboardManager
    private let lastCapture: LastCaptureStore
    private let store: SettingsStore
    private(set) var isCapturing = false
    /// Hooks around the actual capture (the panel hides itself so it is not in the screenshot).
    var beforeCapture: (@MainActor () async -> Void)?
    var afterCapture: (@MainActor () -> Void)?
    /// Reads, copies and shows text captured straight from the screen.
    var textDelivery: TextCaptureDelivery?
    /// Called with each finished capture when "open in editor" is on.
    var openInEditor: (@MainActor (CapturedImage) -> Void)?
    /// The thumbnail that appears in a corner after each capture.
    private(set) var preview: CapturePreviewController?
    /// Saves each finished capture to the history. Returns the entry's id (nil when history is off).
    var recordHistory: (@MainActor (CapturedImage) -> UUID?)?
    /// Sends pictures to the cloud when asked to (the preview's Upload button) or after every capture if that is on.
    var cloud: CloudUploadService?
    /// The app and window of the latest capture, kept for the file name of an upload made from its preview.
    private var lastNaming = NamingContext()
    /// Where the last capture was taken from, in screen coordinates (origin bottom left), so Pin can put it back there.
    private var lastPinFrame: CGRect?

    init(modes: [any CaptureMode], lastCapture: LastCaptureStore, store: SettingsStore, grabber: any ScreenGrabber = ScreenCaptureKitGrabber(), clipboard: ClipboardManager = ClipboardManager()) {
        self.modes = modes
        self.lastCapture = lastCapture
        self.store = store
        self.grabber = grabber
        self.clipboard = clipboard
        self.preview = CapturePreviewController(store: store, actions: CapturePreviewActions(
            edit: { [weak self] image in self?.openInEditor?(image.withSource(nil)) },
            copy: { [weak self] image in try? self?.clipboard.copy(image) },
            save: { [weak self] image in
                guard let self else { return }
                self.save(image, settings: CaptureSettings(store: self.store))
            },
            upload: { [weak self] image, status in
                guard let self else { return }
                self.cloud?.upload(image, context: self.lastNaming, status: status)
            },
            pin: { [weak self] image in PinBoard.pin(image, at: self?.lastPinFrame) }))
    }

    /// Where a capture came from on the screen, in Cocoa coordinates; nil when that is not known (a freehand cut-out, a window that moved).
    static func screenFrame(of target: CaptureTarget?) -> CGRect? {
        func screen(_ id: CGDirectDisplayID) -> NSScreen? {
            NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id }
        }
        switch target {
        case .display(let id): return screen(id)?.frame
        case .rect(let rect, let id):
            guard let frame = screen(id)?.frame else { return nil }
            return CGRect(x: frame.minX + rect.minX, y: frame.maxY - rect.maxY, width: rect.width, height: rect.height)
        case .window(let id):
            guard let info = (CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]])?.first,
                  let dictionary = info[kCGWindowBounds as String] as? NSDictionary, let bounds = CGRect(dictionaryRepresentation: dictionary),
                  let primary = NSScreen.screens.first else { return nil }
            return CGRect(x: bounds.minX, y: primary.frame.height - bounds.maxY, width: bounds.width, height: bounds.height)
        case .polygon, nil: return nil
        }
    }

    func run(modeID: String) {
        guard let mode = modes.first(where: { $0.id == modeID }) else { return }
        Task { await run(mode) }
    }

    private func run(_ mode: any CaptureMode) async {
        guard !isCapturing else {
            // Pressing the scrolling-capture shortcut again while it runs means "finish"; other repeats are ignored.
            if mode.id == "scrollingWindow" { NotificationCenter.default.post(name: .scrollingCaptureStopRequested, object: nil) }
            return
        }
        isCapturing = true
        defer { isCapturing = false }

        guard ensurePermission() else { return }
        if mode.wantsAccessibility { offerAccessibilityOnce() }

        let settings = CaptureSettings(store: store)
        if settings.delaySeconds > 0 { await CountdownHUD().run(seconds: settings.delaySeconds) }
        preview?.dismiss(animated: false)            // never in the next screenshot
        await beforeCapture?()
        defer { afterCapture?() }
        do {
            let result = try await mode.run(CaptureContext(grabber: grabber, includeCursor: settings.includeCursor, labelDisplays: settings.labelDisplays, scrollSpeed: settings.scrollSpeed))
            try deliver(result, settings: settings)
        } catch CaptureError.cancelled {
            // User backed out; nothing to report.
        } catch CaptureError.permissionDenied {
            showPermissionAlert()
        } catch {
            showError(error)
        }
    }

    private func deliver(_ result: CaptureResult, settings: CaptureSettings) throws {
        switch result {
        case .textSource(let image):
            let delivery = textDelivery
            Task { await delivery?.deliver(image) }
        case .image(let image):
            if let source = image.source { lastCapture.target = source }
            // A clipboard problem must not lose the capture: keep going, and report it afterwards.
            var copyError: (any Error)?
            if settings.autoCopyToClipboard {
                do { try clipboard.copy(image) } catch { copyError = error }
            }
            let naming = cloud?.context(for: image.source) ?? NamingContext()
            if settings.autoSave { save(image, settings: settings, naming: naming) }
            lastNaming = naming
            lastPinFrame = Self.screenFrame(of: image.source)
            // From here on the picture carries its history entry, so edits made in the editor are saved back to it.
            let image = recordHistory?(image).map { image.withHistoryID($0) } ?? image
            if settings.openEditor { openInEditor?(image.withSource(nil)) }
            if cloud?.autoUploads == true { cloud?.upload(image.withSource(nil), context: lastNaming) }
            if settings.playSound { NSSound(named: NSSound.Name(settings.soundName))?.play() }
            preview?.show(image.withSource(nil))
            if let copyError { throw copyError }
        }
    }

    /// Encoding a large capture takes a moment, so it runs off the main thread.
    private func save(_ image: CapturedImage, settings: CaptureSettings, naming: NamingContext = NamingContext()) {
        Task.detached {
            do {
                try FileSaver().save(image, to: settings.saveFolder, template: settings.fileTemplate, format: settings.format, jpegQuality: settings.jpegQuality, context: naming)
            } catch {
                await self.showSaveError(error, folder: settings.saveFolder)
            }
        }
    }

    private func showSaveError(_ error: any Error, folder: URL) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Could not save the screenshot"
        alert.informativeText = "The image is still on the clipboard. Check that CaptureDeck can write to \(folder.path)."
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    // MARK: Permission

    /// Returns true when capture may proceed. On the very first attempt this triggers the
    /// system prompt; afterwards it explains how to enable the permission.
    private func ensurePermission() -> Bool {
        if ScreenRecordingPermission.isGranted { return true }
        if !store.bool(SettingID.screenRecordingAsked) {
            store.set(true, for: SettingID.screenRecordingAsked)
            if ScreenRecordingPermission.request() { return true }
            return false  // system prompt is showing; the user retries after allowing
        }
        showPermissionAlert()
        return false
    }

    /// Accessibility is optional (window/object capture falls back to whole windows),
    /// so ask once and carry on without blocking the capture.
    private func offerAccessibilityOnce() {
        guard !AccessibilityPermission.isGranted, !store.bool(SettingID.accessibilityAsked) else { return }
        store.set(true, for: SettingID.accessibilityAsked)
        AccessibilityPermission.requestPrompt()
    }

    private func showPermissionAlert() {
        let alert = NSAlert()
        alert.messageText = "Screen Recording permission needed"
        alert.informativeText = "CaptureDeck needs Screen Recording access to take screenshots. Nothing is recorded or uploaded; captures stay on your Mac.\n\nEnable CaptureDeck in System Settings > Privacy & Security > Screen Recording, then try again (you may need to reopen the app)."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            ScreenRecordingPermission.openSystemSettings()
        }
    }

    private func showError(_ error: any Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Capture failed"
        switch error {
        case CaptureError.noDisplayAvailable: alert.informativeText = "No display was available to capture."
        case CaptureError.captureFailed(let message): alert.informativeText = message
        default: alert.informativeText = error.localizedDescription
        }
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
