import AppKit
import Cloud
import DesignSystem
import Combine
import CoreModels
import EditorEngine
import Platform
import SwiftUI
import UniformTypeIdentifiers

/// One editor window (one tab): toolbar, canvas, and the actions behind the menus.
@MainActor
final class EditorWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate, NSMenuItemValidation, NSToolbarItemValidation {
    let editorDocument: EditorDocument
    weak var store: EditorStore?
    private let viewController: EditorViewController
    private var cancellables = Set<AnyCancellable>()
    private var closeConfirmed = false
    /// Text windows opened from this editor. (Not sheets: Apple's language download prompt is itself a sheet, and cannot open from one.)
    private var textWindows: [RecognizedTextWindow] = []
    /// "Don't Save" was chosen: the edits are gone, and must not be kept anywhere either.
    private var discardedEdits = false
    private var popover: NSPopover?
    private let anchors = TitleBarAnchors()
    /// The user has been told that a project keeps what the redactions hide, for this picture.
    private var acknowledgedProjectRedactions = false
    private var shareButton: NSView? { anchors.share }
    private var saveMoreButton: NSView? { anchors.saveMore }
    private var exportQuality: Double?
    private var alsoSaveProject = false
    private lazy var exportModel: ExportModel = {
        let model = ExportModel(snapshot: { [unowned self] in self.editorDocument.exportImage() },
                                currentFileURL: { [unowned self] in self.editorDocument.fileURL },
                                path: { [unowned self] in
                                    let folder = self.editorDocument.fileURL?.deletingLastPathComponent()
                                        ?? self.editorDocument.projectURL?.deletingLastPathComponent() ?? self.store?.saveFolder
                                    return ((folder?.path ?? "") as NSString).abbreviatingWithTildeInPath })
        model.hasRedactions = { [unowned self] in self.editorDocument.containsRedactions }
        model.cloud = { [weak self] in
            guard let settings = self?.store?.settings else { return CloudSettings() }
            return CloudSettings.make(string: { settings.string($0) }, bool: { settings.bool($0) }, double: { settings.double($0) })
        }
        model.copyLinkAfterUpload = { [weak self] in self?.store?.settings.bool(CloudSettingKey.copyLink) ?? true }
        model.onOpenSettings = { [weak self] in self?.store?.openSettings?() }
        model.onSave = { [weak self] choice, quality, project in
            switch choice {
            case .image(let format): self?.confirmProject(needed: project) { self?.quickSave(format: format, quality: quality, project: project) }
            case .project: self?.confirmProject(needed: true) { self?.quickSaveProject() }
            case .pdf: self?.saveSearchablePDF(nil)
            }
        }
        model.onSaveAs = { [weak self] choice, quality, project in
            switch choice {
            case .image(let format):
                self?.confirmProject(needed: project) {
                    self?.exportQuality = quality; self?.alsoSaveProject = project
                    self?.saveAs(format: format) { _ in }
                }
            case .project: self?.saveProjectAs(nil)
            case .pdf: self?.saveSearchablePDF(nil)
            }
        }
        model.onShareSheet = { [weak self] _ in self?.showShareSheet() }
        model.onReveal = { [weak self] in if let url = self?.editorDocument.fileURL { NSWorkspace.shared.activateFileViewerSelecting([url]) } }
        model.onCopyPath = { [weak self] in
            guard let url = self?.editorDocument.fileURL else { return }
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(url.path, forType: .string)
            ToastView.show("Copied the file path", in: self?.window)
        }
        model.onCopyLink = { [weak self] url in
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(url.absoluteString, forType: .string)
            ToastView.show("Copied the link", in: self?.window)
        }
        return model
    }()

    static let tabbingIdentifier = "app.capturedeck.editor"

    init(editorDocument: EditorDocument, store: EditorStore) {
        self.editorDocument = editorDocument
        self.store = store
        self.viewController = EditorViewController(document: editorDocument, settings: store.settings)

        // Wide enough for the whole tool ribbon when the screen has room; the ribbon scrolls in anything narrower.
        let visible = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1440, height: 900)
        let size = NSSize(width: min(ToolRibbonView.rowWidth, visible.width - 40), height: min(800, visible.height - 40))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.contentViewController = viewController
        window.setContentSize(size)
        window.minSize = NSSize(width: 520, height: 340)
        window.isReleasedWhenClosed = false
        window.tabbingMode = .preferred
        window.tabbingIdentifier = Self.tabbingIdentifier
        window.title = editorDocument.title
        window.center()
        super.init(window: window)
        viewController.dragOutProvider = { [weak self] in self?.dragOutFile() }
        viewController.onShowText = { [weak self] text in self?.showRecognizedText(text) }
        viewController.onSavePDF = { [weak self] in self?.saveSearchablePDF(nil) }
        window.delegate = self

        let toolbar = NSToolbar(identifier: "app.capturedeck.editor.toolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        window.toolbarStyle = .unified
        window.isOpaque = true
        window.backgroundColor = EditorTheme.panel   // the title bar and toolbar strip: one surface with the tool ribbon below
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none        // the title bar and the glass ribbon read as one surface

        viewController.scrollView.onFilesDropped = { [weak self] urls in self?.store?.open(urls: urls) }
        editorDocument.$title.sink { [weak window] in window?.title = $0 }.store(in: &cancellables)
        editorDocument.$fileURL.combineLatest(editorDocument.$projectURL).sink { [weak window] image, project in window?.representedURL = project ?? image }.store(in: &cancellables)
        editorDocument.$undoNames.combineLatest(editorDocument.$redoNames).sink { [weak self] _ in
            self?.window?.isDocumentEdited = self?.editorDocument.isDirty ?? false
            self?.window?.toolbar?.validateVisibleItems()
        }.store(in: &cancellables)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // MARK: Actions (menus and toolbar)

    @objc func performUndo(_ sender: Any?) { editorDocument.undo() }
    @objc func performRedo(_ sender: Any?) { editorDocument.redo() }
    @objc func rotateRight(_ sender: Any?) { editorDocument.apply(.rotate(quarterTurns: 1)) }
    @objc func rotateLeft(_ sender: Any?) { editorDocument.apply(.rotate(quarterTurns: 3)) }
    @objc func flipHorizontal(_ sender: Any?) { editorDocument.apply(.flipHorizontal) }
    @objc func flipVertical(_ sender: Any?) { editorDocument.apply(.flipVertical) }
    static func instancesRespond(toSelectorNamed name: String) -> Bool { instancesRespond(to: NSSelectorFromString(name)) }
    @objc func showTab0(_ sender: Any?) { viewController.selectTab(.annotate) }
    @objc func showTab1(_ sender: Any?) { viewController.selectTab(.redact) }
    @objc func showTab2(_ sender: Any?) { viewController.selectTab(.image) }
    @objc func showTab3(_ sender: Any?) { viewController.selectTab(.beautify) }
    @objc func zoomIn(_ sender: Any?) { viewController.scrollView.zoom(by: 1.25) }
    @objc func zoomOut(_ sender: Any?) { viewController.scrollView.zoom(by: 0.8) }
    @objc func zoomFit(_ sender: Any?) { viewController.scrollView.zoomToFit(animated: true) }
    @objc func zoomActual(_ sender: Any?) { viewController.scrollView.zoomActualSize() }

    /// Copies the selected area if there is one, otherwise the whole picture.
    @objc func copyImage(_ sender: Any?) {
        let image = editorDocument.selectionImage() ?? editorDocument.exportImage()
        do {
            try ClipboardManager().copy(image)
            let px = image.pixelSize
            let what = editorDocument.selection != nil ? "Selection copied" : "Image copied"
            if store?.settings.bool("capture.closeEditorAfterCopy") == true {
                // The clipboard already holds the image; leave without the discard prompt.
                forceClose()
                return
            }
            ToastView.show("\(what) to clipboard  ·  \(Int(px.width)) × \(Int(px.height))", in: window)
        } catch { NSSound.beep() }
    }

    // MARK: Pin, Share, Save menus

    @objc func pinToScreen(_ sender: Any?) {
        PinnedPicture.pin(editorDocument.selectionImage() ?? editorDocument.exportImage())
        ToastView.show("Pinned · double-click it to close", symbol: "pin", in: window)
    }

    private func show(_ popoverContent: NSViewController, from anchor: NSView?) {
        popover?.close()
        guard let anchor else { return }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = popoverContent
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxY)
        self.popover = popover
    }

    @objc func showSaveMenu(_ sender: Any?) {
        let host = NSHostingController(rootView: SaveMenuView(model: exportModel, close: { [weak self] in self?.popover?.close() }))
        show(host, from: saveMoreButton)
    }

    @objc func showShareMenu(_ sender: Any?) {
        exportModel.showImgbb = false
        exportModel.uploadState = .idle
        let host = NSHostingController(rootView: ShareMenuView(model: exportModel, close: { [weak self] in self?.popover?.close() }))
        show(host, from: shareButton)
    }

    private func showShareSheet() {
        guard let anchor = shareButton else { return }
        let image = editorDocument.exportImage().cgImage
        let items: [Any] = [editorDocument.fileURL ?? NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))]
        NSSharingServicePicker(items: items).show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
    }

    /// Saves into the Save folder with the chosen format, without asking where.
    private func quickSave(format: ImageFileFormat, quality: Double, project: Bool) {
        let folder = store?.saveFolder ?? FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
        do {
            let url = try FileSaver().save(editorDocument.exportImage(), to: folder, template: editorDocument.title, format: format, jpegQuality: quality)
            editorDocument.fileURL = url
            editorDocument.title = url.deletingPathExtension().lastPathComponent
            editorDocument.markSaved()
            window?.isDocumentEdited = false
            if project { writeProject(next: url) }
            ToastView.show("Saved \(url.lastPathComponent)" + (project ? " and its project" : ""), in: window)
        } catch {
            ToastView.show("Could not save to \(folder.lastPathComponent)", symbol: "exclamationmark.triangle", in: window)
        }
    }

    /// Writes the editable project beside a saved picture (same name, `.deck`).
    @discardableResult
    private func writeProject(next url: URL) -> Bool {
        do {
            let project = url.deletingPathExtension().appendingPathExtension(ProjectFile.fileExtension)
            try editorDocument.saveProject(to: project)
            editorDocument.title = url.deletingPathExtension().lastPathComponent
            return true
        } catch { ToastView.show("Could not save the project", symbol: "exclamationmark.triangle", in: window); return false }
    }

    /// Saves the project without asking where: back to its own file, or into the Save folder the first time.
    private func quickSaveProject() {
        let target = editorDocument.projectURL
            ?? EditorDocument.freeProjectURL(named: editorDocument.title, in: store?.saveFolder ?? FileManager.default.temporaryDirectory)
        do {
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try editorDocument.saveProject(to: target)
            window?.isDocumentEdited = false
            ToastView.show("Saved project \(target.lastPathComponent)", symbol: "square.stack.3d.up", in: window)
        } catch { ToastView.show("Could not save the project", symbol: "exclamationmark.triangle", in: window) }
    }

    /// Before a project is written for a picture that hides details: a project keeps the original, so say so once and let the user decide.
    private func confirmProject(needed: Bool, proceed: @escaping () -> Void) {
        guard needed, editorDocument.containsRedactions, !acknowledgedProjectRedactions, let window else { return proceed() }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "This project keeps what you hid"
        alert.informativeText = "A project holds the original picture, so the blur, pixelation and covers in it can be undone by anyone who opens the .deck file. Share the picture, not the project."
        alert.addButton(withTitle: "Save the Project")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            self?.acknowledgedProjectRedactions = true
            proceed()
        }
    }

    @objc func saveProjectAs(_ sender: Any?) {
        guard let window else { return }
        if editorDocument.containsRedactions, !acknowledgedProjectRedactions {
            return confirmProject(needed: true) { [weak self] in self?.saveProjectAs(nil) }
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.init(filenameExtension: ProjectFile.fileExtension) ?? .data]
        panel.nameFieldStringValue = "\(editorDocument.title).\(ProjectFile.fileExtension)"
        panel.directoryURL = editorDocument.projectURL?.deletingLastPathComponent() ?? store?.saveFolder
        panel.canCreateDirectories = true
        panel.message = "An editable project keeps every annotation as an object you can change later."
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            do {
                try self.editorDocument.saveProject(to: url)
                self.window?.isDocumentEdited = false
                ToastView.show("Saved project \(url.lastPathComponent)", in: self.window)
            } catch { ToastView.show("Could not save the project", symbol: "exclamationmark.triangle", in: self.window) }
        }
    }

    /// A temporary PNG of the finished picture, for dragging out of the editor.
    func dragOutFile() -> URL? {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("capturedeck-drag", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("\(editorDocument.title).png")
        guard let data = try? FileSaver().encodedData(editorDocument.exportImage(), format: .png) else { return nil }
        return (try? data.write(to: url, options: .atomic)) != nil ? url : nil
    }

    // MARK: Resize, canvas size, rotate by angle (dialogs)

    private var backgroundFill: RGBAColor { RGBAColor(hex: store?.settings.string("editor.backgroundFill") ?? "") ?? .white }

    private func present<Content: View>(_ makeContent: (@escaping () -> Void) -> Content) {
        guard let window else { return }
        let sheet = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
        let dismiss = { [weak window, weak sheet] in
            if let window, let sheet { window.endSheet(sheet) }
        }
        sheet.contentViewController = NSHostingController(rootView: makeContent(dismiss))
        window.beginSheet(sheet)
    }

    @objc func copyTextFromPicture(_ sender: Any?) { viewController.extractText(show: false) }
    @objc func showTextInPicture(_ sender: Any?) { viewController.extractText(show: true) }

    func showRecognizedText(_ text: String) {
        guard let window, window.attachedSheet == nil else { return }
        let wanted = TranslationSettings(store: store?.settings)
        if wanted.enabled {
            let shown = RecognizedTextWindow(
                text: text, copy: { [weak self] edited in self?.viewController.copyText(edited) }, translation: wanted,
                replaceInPicture: { [weak self] model in await self?.viewController.replaceTextWithTranslation(using: model) ?? false },
                onClosed: { [weak self] closed in self?.textWindows.removeAll { $0 === closed } })
            textWindows.append(shown)
            shown.show()
            return
        }
        let sheet = TextSheetWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
        let dismiss = { [weak window, weak sheet] in
            if let window, let sheet { window.endSheet(sheet) }
        }
        let settings = TranslationSettings(store: store?.settings)
        let model = TranslationModel.make(settings: settings)
        if let model, settings.copiesResult { model.onResult = { [weak self] translated in self?.viewController.copyText(translated) } }
        sheet.contentViewController = NSHostingController(rootView: RecognizedTextSheet(
            text: text, copy: { [weak self] edited in self?.viewController.copyText(edited) }, close: dismiss,
            translation: model,
            replaceInPicture: { [weak self] model in
                guard let self else { return }
                if await self.viewController.replaceTextWithTranslation(using: model) { dismiss() }
            }))
        window.beginSheet(sheet)
    }

    @objc func saveSearchablePDF(_ sender: Any?) {
        guard let window else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = "\(editorDocument.title).pdf"
        panel.message = "The PDF looks like the picture, and its text can be searched and selected."
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            ToastView.show("Reading the text…", symbol: "doc.text.viewfinder", in: self.window)
            Task {
                do {
                    guard let data = await self.viewController.searchablePDF() else { throw CocoaError(.fileWriteUnknown) }
                    try data.write(to: url, options: .atomic)
                    ToastView.show("Saved \(url.lastPathComponent)", in: self.window)
                } catch {
                    let alert = NSAlert(error: error)
                    alert.messageText = "Could not save the PDF"
                    if let window = self.window { _ = await alert.beginSheetModal(for: window) } else { alert.runModal() }
                }
            }
        }
    }

    @objc func resizeImage(_ sender: Any?) {
        let size = editorDocument.workingImage.pixelSize
        let keep = store?.settings.bool("editor.resizeKeepProportions") ?? true
        present { dismiss in
            ResizeSheet(original: (Int(size.width), Int(size.height)), keepProportions: keep,
                        onApply: { [weak self] w, h in dismiss(); self?.editorDocument.apply(.resize(width: w, height: h)) },
                        onCancel: dismiss)
        }
    }

    /// Quick resize from the menu; the percentage is the menu item's tag.
    @objc func resizeByPercent(_ sender: NSMenuItem) {
        let size = editorDocument.workingImage.pixelSize
        let target = ResizeMath.size(from: (Int(size.width), Int(size.height)), percent: Double(sender.tag))
        guard ResizeMath.isValid(width: target.width, height: target.height) else { NSSound.beep(); return }
        editorDocument.apply(.resize(width: target.width, height: target.height))
    }

    @objc func canvasSize(_ sender: Any?) {
        let size = editorDocument.workingImage.pixelSize
        let fill = backgroundFill
        present { dismiss in
            CanvasSizeSheet(original: (Int(size.width), Int(size.height)), fill: fill,
                            onApply: { [weak self] w, h, anchor, color in
                                dismiss(); self?.editorDocument.apply(.canvasSize(width: w, height: h, anchor: anchor, fill: color))
                            }, onCancel: dismiss)
        }
    }

    @objc func rotateImageByAngle(_ sender: Any?) {
        let fill = backgroundFill
        present { dismiss in
            RotateSheet(fill: fill,
                        onApply: { [weak self] degrees, color in dismiss(); self?.editorDocument.apply(.rotateByAngle(degrees: degrees, fill: color)) },
                        onCancel: dismiss)
        }
    }

    // MARK: Objects (annotations)

    @objc func duplicateObjects(_ sender: Any?) { editorDocument.duplicateAnnotations(ids: editorDocument.selectedAnnotationIDs) }
    @objc func deleteObjects(_ sender: Any?) { editorDocument.deleteSelectedAnnotations() }
    @objc func bringObjectsToFront(_ sender: Any?) { editorDocument.reorderAnnotations(ids: editorDocument.selectedAnnotationIDs, .toFront) }
    @objc func sendObjectsToBack(_ sender: Any?) { editorDocument.reorderAnnotations(ids: editorDocument.selectedAnnotationIDs, .toBack) }

    @objc func selectEverything(_ sender: Any?) {
        if viewController.selectAllMeansObjects { viewController.selectAllObjects() } else { editorDocument.selectAll() }
    }
    @objc func deselect(_ sender: Any?) { editorDocument.clearSelection() }
    @objc func cropToSelection(_ sender: Any?) { editorDocument.cropToSelection() }
    @objc func deleteSelectedArea(_ sender: Any?) { viewController.eraseArea() }
    @objc func fillSelectedArea(_ sender: Any?) { viewController.fillArea() }

    @objc func duplicateSelection(_ sender: Any?) {
        guard let image = editorDocument.selectionImage() else { return }
        store?.open(image: image, title: "\(editorDocument.title) selection")
    }

    @objc func chooseTool(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        viewController.selectTool(id: id)
    }


    @objc func saveDocument(_ sender: Any?) { save { _ in } }
    @objc func saveDocumentAs(_ sender: Any?) { saveAs { _ in } }

    // MARK: Saving

    /// Save writes to the file this editorDocument was last saved to; otherwise it asks where.
    /// (Files opened from disk are never overwritten silently: they go through Save As.)
    func save(completion: @escaping (Bool) -> Void) {
        // A document opened from (or saved as) an editable project saves back to that project.
        if editorDocument.projectURL != nil, editorDocument.fileURL == nil {
            confirmProject(needed: true) { [weak self] in
                self?.quickSaveProject()
                completion(self?.editorDocument.isDirty == false)
            }
            return
        }
        if let url = editorDocument.fileURL { write(to: url, completion: completion) } else { saveAs(completion: completion) }
    }

    func saveAs(format preferred: ImageFileFormat? = nil, completion: @escaping (Bool) -> Void) {
        guard let window else { return completion(false) }
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = editorDocument.title
        // Format picker, so the chosen file type (PNG / JPEG / TIFF) is always visible and changeable.
        let configuredFormat = store.flatMap { ImageFileFormat(rawValue: $0.settings.string("capture.format")) }
        let picker = FormatPicker(panel: panel, initial: preferred ?? editorDocument.fileURL.flatMap { ImageFileFormat(fileExtension: $0.pathExtension) } ?? configuredFormat ?? .png)
        panel.accessoryView = picker.view
        panel.isExtensionHidden = false
        // Starts in the file's own folder, else in the "Save folder" from Settings > Output (when it exists), else Pictures.
        let configured = store?.saveFolder
        let configuredExists = configured.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        panel.directoryURL = editorDocument.fileURL?.deletingLastPathComponent()
            ?? (configuredExists ? configured : nil)
            ?? FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, var url = panel.url else { return completion(false) }
            if ImageFileFormat(fileExtension: url.pathExtension) == nil { url.appendPathExtension(picker.format.fileExtension) }
            self?.write(to: url, completion: completion)
        }
    }

    private func write(to url: URL, completion: (Bool) -> Void) {
        let format = ImageFileFormat(fileExtension: url.pathExtension) ?? .png
        do {
            try FileSaver().write(editorDocument.exportImage(), to: url, format: format, jpegQuality: exportQuality ?? format.defaultQuality)
            if alsoSaveProject { writeProject(next: url) }
            exportQuality = nil; alsoSaveProject = false
            editorDocument.fileURL = url
            editorDocument.title = url.deletingPathExtension().lastPathComponent
            editorDocument.markSaved()
            window?.isDocumentEdited = false
            ToastView.show("Saved as \(format.displayName)  ·  \(url.lastPathComponent)", in: window)
            completion(true)
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Could not save the image"
            alert.informativeText = "Check that CaptureDeck can write to \(url.deletingLastPathComponent().path)."
            if let window { alert.beginSheetModal(for: window) } else { alert.runModal() }
            completion(false)
        }
    }

    // MARK: Closing

    /// Closes without the unsaved-changes prompt (used after the image has been copied on purpose).
    func forceClose() {
        closeConfirmed = true
        window?.close()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        let ask = store?.settings.bool("editor.askBeforeDiscard") ?? true
        guard editorDocument.isDirty, ask, !closeConfirmed else { return true }

        let alert = NSAlert()
        alert.messageText = "Save changes to “\(editorDocument.title)”?"
        alert.informativeText = "Your edits will be lost if you don’t save them."
        alert.addButton(withTitle: "Save…")
        alert.addButton(withTitle: "Don’t Save")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: sender) { [weak self] response in
            guard let self else { return }
            switch response {
            case .alertFirstButtonReturn:
                self.save { saved in if saved { self.closeConfirmed = true; sender.close() } }
            case .alertSecondButtonReturn:
                self.closeConfirmed = true
                self.discardedEdits = true
                sender.close()
            default: break
            }
        }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        popover?.close()
        textWindows.forEach { $0.closeWindow() }
        // The picture made for dragging out is only needed while the editor is open.
        try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory.appendingPathComponent("capturedeck-drag", isDirectory: true))
        store?.controllerDidClose(self, keepEdits: !discardedEdits)
    }

    // MARK: Validation

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(performUndo(_:)):
            item.title = editorDocument.undoName.map { "Undo \($0)" } ?? "Undo"
            return editorDocument.canUndo
        case #selector(performRedo(_:)):
            item.title = editorDocument.redoName.map { "Redo \($0)" } ?? "Redo"
            return editorDocument.canRedo
        case #selector(copyImage(_:)):
            item.title = editorDocument.selection == nil ? "Copy Image" : "Copy Selection"
            return true
        case #selector(duplicateObjects(_:)), #selector(deleteObjects(_:)), #selector(bringObjectsToFront(_:)), #selector(sendObjectsToBack(_:)):
            return !editorDocument.selectedAnnotationIDs.isEmpty
        case #selector(deselect(_:)), #selector(cropToSelection(_:)), #selector(duplicateSelection(_:)),
             #selector(deleteSelectedArea(_:)), #selector(fillSelectedArea(_:)):
            return editorDocument.selection != nil
        case #selector(chooseTool(_:)):
            item.state = (item.representedObject as? String) == viewController.activeTool.descriptor.id ? .on : .off
            return true
        default: return true
        }
    }

    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        switch item.itemIdentifier {
        case .undo: editorDocument.canUndo
        case .redo: editorDocument.canRedo
        default: true
        }
    }

    // MARK: Toolbar

    private struct ToolbarEntry {
        let id: NSToolbarItem.Identifier
        let label: String
        let symbols: [String]
        let color: String
        let action: Selector
    }

    private static let entries: [ToolbarEntry] = [
        .init(id: .cropSelection, label: "Crop to Selection", symbols: ["crop"], color: ToolIcons.crop, action: #selector(cropToSelection(_:))),
        .init(id: .undo, label: "Undo", symbols: ["arrow.uturn.backward"], color: ToolIcons.history, action: #selector(performUndo(_:))),
        .init(id: .redo, label: "Redo", symbols: ["arrow.uturn.forward"], color: ToolIcons.history, action: #selector(performRedo(_:))),
        .init(id: .rotateLeft, label: "Rotate Left", symbols: ["rotate.left", "arrow.counterclockwise"], color: ToolIcons.rotate, action: #selector(rotateLeft(_:))),
        .init(id: .rotateRight, label: "Rotate Right", symbols: ["rotate.right", "arrow.clockwise"], color: ToolIcons.rotate, action: #selector(rotateRight(_:))),
        .init(id: .flipH, label: "Flip Horizontal", symbols: ["flip.horizontal", "arrow.left.and.right"], color: ToolIcons.flip, action: #selector(flipHorizontal(_:))),
        .init(id: .flipV, label: "Flip Vertical", symbols: ["arrow.up.and.down"], color: ToolIcons.flip, action: #selector(flipVertical(_:))),
        .init(id: .zoomOut, label: "Zoom Out", symbols: ["minus.magnifyingglass"], color: ToolIcons.zoom, action: #selector(zoomOut(_:))),
        .init(id: .zoomIn, label: "Zoom In", symbols: ["plus.magnifyingglass"], color: ToolIcons.zoom, action: #selector(zoomIn(_:))),
        .init(id: .zoomFit, label: "Fit to Window", symbols: ["arrow.up.left.and.down.right.magnifyingglass", "rectangle.expand.vertical"], color: ToolIcons.zoom, action: #selector(zoomFit(_:))),
        .init(id: .zoomActual, label: "Actual Size", symbols: ["1.magnifyingglass"], color: ToolIcons.zoom, action: #selector(zoomActual(_:))),
        .init(id: .pin, label: "Pin", symbols: ["pin"], color: ToolIcons.copy, action: #selector(pinToScreen(_:))),
        .init(id: .share, label: "Share", symbols: ["square.and.arrow.up"], color: ToolIcons.copy, action: #selector(showShareMenu(_:))),
        .init(id: .saveMore, label: "More ways to save", symbols: ["chevron.down"], color: ToolIcons.save, action: #selector(showSaveMenu(_:))),
        .init(id: .copy, label: "Copy", symbols: ["doc.on.doc"], color: ToolIcons.copy, action: #selector(copyImage(_:))),
        .init(id: .save, label: "Save", symbols: ["square.and.arrow.down"], color: ToolIcons.save, action: #selector(saveDocument(_:))),
    ]

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        // Zoom lives in the pill at the bottom right of the picture (and the View menu), so the title bar stays calm.
        [.undo, .redo, .flexibleSpace, .actions]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar) + [.cropSelection, .rotateLeft, .rotateRight, .flipH, .flipV, .zoomOut, .zoomIn, .zoomFit, .zoomActual]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        if identifier == .actions {
            let item = NSToolbarItem(itemIdentifier: identifier)
            item.label = "Actions"
            item.paletteLabel = "Copy, Pin, Share and Save"
            let host = NSHostingView(rootView: TitleBarActions(
                anchors: anchors,
                copy: { [weak self] in self?.copyImage(nil) }, pin: { [weak self] in self?.pinToScreen(nil) },
                share: { [weak self] in self?.showShareMenu(nil) }, save: { [weak self] in self?.saveDocument(nil) },
                saveMore: { [weak self] in self?.showSaveMenu(nil) }))
            host.frame = NSRect(origin: .zero, size: host.fittingSize)
            item.view = host
            return item
        }
        guard let entry = Self.entries.first(where: { $0.id == identifier }) else { return nil }
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.label = entry.label
        item.paletteLabel = entry.label
        item.toolTip = entry.label
        let image = ToolIcons.image(symbols: entry.symbols, color: RGBAColor(hex: entry.color) ?? .black, description: entry.label)
        if identifier == .copy || identifier == .save {
            // Copy and Save are the two things people finish with: named buttons, Save in the accent colour.
            let primary = identifier == .save
            let button = NSButton(title: entry.label, image: image ?? NSImage(), target: self, action: entry.action)
            button.bezelStyle = .rounded
            button.imagePosition = .imageLeading
            if primary {
                button.bezelColor = EditorTheme.primary
                button.contentTintColor = .white
                button.attributedTitle = NSAttributedString(string: entry.label, attributes: [
                    .foregroundColor: NSColor.white, .font: NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)])
            }
            button.toolTip = primary ? "Save (⌘S)" : "Copy (⌘C)"
            item.view = button
            return item
        }
        item.image = image
        item.target = self
        item.action = entry.action
        item.isBordered = true
        return item
    }
}

private extension NSToolbarItem.Identifier {
    static let cropSelection = Self("cropSelection")
    static let undo = Self("undo")
    static let redo = Self("redo")
    static let rotateLeft = Self("rotateLeft")
    static let rotateRight = Self("rotateRight")
    static let flipH = Self("flipH")
    static let flipV = Self("flipV")
    static let zoomOut = Self("zoomOut")
    static let zoomIn = Self("zoomIn")
    static let zoomFit = Self("zoomFit")
    static let zoomActual = Self("zoomActual")
    static let actions = Self("actions")
    static let copy = Self("copy")
    static let pin = Self("pin")
    static let share = Self("share")
    static let saveMore = Self("saveMore")
    static let save = Self("save")
}


/// The "Format" pop-up in the Save panel. Choosing a format updates the file type and the extension in the name field.
@MainActor
private final class FormatPicker: NSObject {
    private(set) var format: ImageFileFormat
    private weak var panel: NSSavePanel?
    private let popup = NSPopUpButton(frame: .zero, pullsDown: false)
    let view = NSView()

    init(panel: NSSavePanel, initial: ImageFileFormat) {
        self.panel = panel
        self.format = initial
        super.init()
        for format in ImageFileFormat.available { popup.addItem(withTitle: format.displayName) }
        popup.selectItem(at: ImageFileFormat.available.firstIndex(of: initial) ?? 0)
        popup.target = self
        popup.action = #selector(changed)
        let label = NSTextField(labelWithString: "Format:")
        let stack = NSStackView(views: [label, popup])
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -8),
        ])
        view.frame = NSRect(x: 0, y: 0, width: 320, height: 40)
        apply()
    }

    @objc private func changed() {
        format = ImageFileFormat.available[max(popup.indexOfSelectedItem, 0)]
        apply()
    }

    private func apply() {
        guard let panel else { return }
        panel.allowedContentTypes = [format.contentType]
        let base = (panel.nameFieldStringValue as NSString).deletingPathExtension
        panel.nameFieldStringValue = base + "." + format.fileExtension
    }
}
