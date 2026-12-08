import CoreModels
import AppKit
import Combine
import ImageIO
import UniformTypeIdentifiers
import DesignSystem
import EditorEngine
import Settings
import SwiftUI

/// The editor's content: the zoomable canvas and a status bar.
@MainActor
final class EditorViewController: NSViewController, ToolHost, NSTextViewDelegate {
    let document: EditorDocument
    let scrollView = ZoomScrollView(frame: .zero)
    private let canvas = CanvasView(frame: .zero)
    private let statusLabel = NSTextField(labelWithString: "")
    private let zoomModel = ZoomModel()
    /// The colour the Pick Color tool last picked.
    private var lastPicked: RGBAColor?
    /// Where copied colour values go (replaceable in tests).
    var colorPasteboard = NSPasteboard.general
    /// The colour last picked for the Paint Bucket (used when there is no saved setting to hold it).
    private var bucketColor: RGBAColor?
    private var cancellables = Set<AnyCancellable>()
    private let settings: SettingsStore?
    private let tools = EditorToolRegistry.makeTools()
    private(set) var activeTool: any EditorTool
    /// Called when the active tool changes (to keep the toolbar in step).
    var onToolChanged: ((EditorToolDescriptor) -> Void)?
    private let optionsModel = ToolOptionsModel()
    private let ribbonModel = ToolRibbonModel()
    /// The panel on the right (Adjust, Beautify, Auto-redact, Stamps, Remove Background) and the models behind it.
    let inspector: InspectorState
    private var inspectorHost: NSHostingView<InspectorView>?
    private var scrollTrailingToWindow: NSLayoutConstraint?
    private var scrollTrailingToInspector: NSLayoutConstraint?
    private var inspectorConstraints: [NSLayoutConstraint] = []
    private weak var optionsAnchorView: NSView?
    /// The ribbon tab that is open. Beautify swaps the canvas for a preview of the finished picture.
    private(set) var tab = EditorTab.annotate
    private let beautifyPreview = BeautifyPreviewView()
    private let adjustRenderer = LatestRenderer()
    /// The tool and selection in use before the Beautify tab was opened.
    private var beautifyReturn: (toolID: String, selection: [UUID])?
    private var previewToken = UUID()
    private var zoomHostView: NSView?
    /// Gives the file to drag out of the editor (set by the window).
    var dragOutProvider: () -> URL? = { nil }
    /// The scale the ruler was last calibrated to, so switching to pixels and back does not lose it.
    private var calibratedScale: MeasurementScale?
    private var textEditor: (view: NSTextView, annotationID: UUID?, rect: CGRect, style: AnnotationStyle, kind: TextEditKind)?
    private var optionsBar: NSHostingView<ToolOptionsView>?
    private var optionsHeight: NSLayoutConstraint?
    private var objectBar: NSHostingView<ObjectActionBar>?
    private let objectBarModel = ObjectBarModel()
    /// A burst of style edits (dragging a slider) becomes one undo step, committed shortly after the last edit.
    private var pendingStyleEdit: (original: [Annotation], work: DispatchWorkItem)?
    private var didInitialFit = false
    private var lastPixelSize = CGSize.zero
    /// The image on screen. (`@Published` notifies before the property changes, so never re-read the document here.)
    private var shownImage: CGImage?
    private var shownSelection: EditorSelection?

    init(document: EditorDocument, settings: SettingsStore?) {
        self.document = document
        self.settings = settings
        self.inspector = InspectorState(document: document, settings: settings)
        let preferred = settings?.string("editor.defaultTool") ?? EditorToolRegistry.defaultToolID
        let tools = self.tools
        activeTool = tools.first { $0.descriptor.id == preferred } ?? tools[0]
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func loadView() {
        let container = NSView()
        // The dotted pasteboard fills the whole editor; the bars sit on top of it and the picture floats above it.
        let backdrop = DotGridView()
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(backdrop)
        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: container.topAnchor), backdrop.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            backdrop.leadingAnchor.constraint(equalTo: container.leadingAnchor), backdrop.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = canvas

        // The picture's size (and the selection's), bottom-left.
        let chip = StatusChip(label: statusLabel)
        chip.translatesAutoresizingMaskIntoConstraints = false
        let drag = NSHostingView(rootView: DragOutChip(provider: { [weak self] in self?.dragOutProvider() }))
        drag.translatesAutoresizingMaskIntoConstraints = false
        drag.sizingOptions = [.intrinsicContentSize]

        // Zoom control, bottom-right.
        zoomModel.onSlide = { [weak self] percent in self?.scrollView.zoom(toPercent: percent, animated: false) }
        zoomModel.onStep = { [weak self] zoomIn in self?.scrollView.zoom(by: zoomIn ? 1.25 : 0.8) }
        zoomModel.onFit = { [weak self] in self?.scrollView.zoomToFit(animated: true) }
        zoomModel.onPercent = { [weak self] percent in self?.scrollView.zoom(toPercent: percent) }
        let zoomHost = NSHostingView(rootView: ZoomBar(model: zoomModel))
        zoomHost.translatesAutoresizingMaskIntoConstraints = false

        let options = NSHostingView(rootView: ToolOptionsView(model: optionsModel))
        options.translatesAutoresizingMaskIntoConstraints = false
        options.sizingOptions = []          // the bar's height is ours to set; its content must not push back
        optionsBar = options
        let height = options.heightAnchor.constraint(equalToConstant: Self.optionsHeightOneLine)
        optionsHeight = height

        let ribbon = NSHostingView(rootView: ToolRibbonView(model: ribbonModel, beautify: inspector.beautify))
        ribbon.translatesAutoresizingMaskIntoConstraints = false
        ribbon.sizingOptions = []
        let ribbonHeight = ribbon.heightAnchor.constraint(equalToConstant: ToolRibbonView.height)

        optionsAnchorView = options
        beautifyPreview.translatesAutoresizingMaskIntoConstraints = false
        beautifyPreview.isHidden = true
        zoomHostView = zoomHost

        container.addSubview(ribbon)
        container.addSubview(options)
        container.addSubview(scrollView)
        container.addSubview(beautifyPreview)
        container.addSubview(chip)
        container.addSubview(drag)
        container.addSubview(zoomHost)
        let toWindow = scrollView.trailingAnchor.constraint(equalTo: container.trailingAnchor)
        scrollTrailingToWindow = toWindow
        NSLayoutConstraint.activate([
            toWindow,
            beautifyPreview.topAnchor.constraint(equalTo: scrollView.topAnchor),
            beautifyPreview.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor),
            beautifyPreview.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
            beautifyPreview.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor),
            ribbon.topAnchor.constraint(equalTo: container.topAnchor),
            ribbon.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            ribbon.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            ribbonHeight,
            options.topAnchor.constraint(equalTo: ribbon.bottomAnchor),
            options.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            options.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            height,
            scrollView.topAnchor.constraint(equalTo: options.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            chip.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            chip.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -14),
            drag.leadingAnchor.constraint(equalTo: chip.trailingAnchor, constant: 8),
            drag.centerYAnchor.constraint(equalTo: chip.centerYAnchor),
            zoomHost.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor, constant: -16),
            zoomHost.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -14),
        ])

        // Floats beside the selected object; positioned by hand (see `updateObjectBar`).
        let objectBar = NSHostingView(rootView: ObjectActionBar(model: objectBarModel, perform: { [weak self] action in self?.perform(action) }))
        objectBar.sizingOptions = []
        objectBar.frame = NSRect(origin: .zero, size: ObjectActionBar.size)
        objectBar.isHidden = true
        container.addSubview(objectBar)
        self.objectBar = objectBar
        view = container
    }

    /// The options bar's height: one line, or two when the controls do not fit the window's width.
    private static let optionsHeightOneLine: CGFloat = 48
    private static let optionsHeightTwoLines: CGFloat = 92

    override func viewDidLoad() {
        super.viewDidLoad()
        show(document.displayImage)

        selectWholePictureIfWanted()
        canvas.activeTool = activeTool
        canvas.toolContext = { [weak self] in
            guard let self else { return ToolContext(document: EditorDocument(original: .placeholder, title: ""), zoom: 1, style: .default) }
            var context = ToolContext(document: self.document,
                                      zoom: self.scrollView.magnification * (self.view.window?.backingScaleFactor ?? 2),
                                      style: self.currentToolStyle(), host: self)
            context.cropOnSelectionDrag = self.settings?.bool("editor.cropOnDrag") ?? true
            context.keepWholeImageSelected = self.settings?.bool("editor.selectAllOnOpen") ?? true
            context.curvedLines = self.settings?.bool("editor.curvedLines") ?? true
            context.textOptions = self.textOptions
            context.keepsLineBreaks = self.keepsLineBreaks
            return context
        }
        canvas.previewProvider = { [weak self] in self?.activeTool.previewAnnotations ?? [] }
        optionsModel.$wraps.removeDuplicates()
            .sink { [weak self] wraps in self?.applyOptionsHeight(wraps: wraps) }.store(in: &cancellables)
        canvas.onToolStatusChanged = { [weak self] in self?.syncOptions() }
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.publisher(for: NSView.boundsDidChangeNotification, object: scrollView.contentView)
            .sink { [weak self] _ in self?.updateObjectBar() }.store(in: &cancellables)
        // Extract Text reads the picture as it looks: after anything on it changes (an undo, say), it reads again.
        document.$annotations.map { _ in () }.merge(with: document.$workingImage.map { _ in () })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.refreshTextTool() }
            .store(in: &cancellables)
        settings?.changes.filter { $0.hasPrefix("editor.ocr.") }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshTextTool() }
            .store(in: &cancellables)
        settings?.changes.filter { $0.hasPrefix("editor.stamps.") && $0 != StampModel.recentKey }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.inspector.stamps.reloadSettings() }
            .store(in: &cancellables)
        canvas.onPickColor = { [weak self] color in self?.applyPickedColor(color) }
        canvas.onExitTool = { [weak self] in self?.leaveCurrentTool() }
        canvas.onObjectAction = { [weak self] action in self?.perform(action) }
        canvas.onSelectObject = { [weak self] point in
            guard let self, let hit = self.document.annotation(at: point, tolerance: 6 / max(self.scrollView.magnification, 0.01)) else { return false }
            if !self.document.selectedAnnotationIDs.contains(hit.id) { self.document.selectAnnotations([hit.id]) }
            return true
        }
        canvas.onToolKey = { [weak self] key in self?.selectTool(key: key) ?? false }
        canvas.onCycleTool = { [weak self] backwards in self?.cycleTool(backwards: backwards) }
        canvas.showSelectionSize = settings?.bool("editor.showSelectionSize") ?? true

        document.$selection
            .sink { [weak self] selection in
                self?.shownSelection = selection       // the passed value is the new one; never re-read the document here
                self?.canvas.selection = selection
                if self?.optionsModel.isAreaTool == true { self?.optionsModel.areaSelection = self?.areaBounds(selection) }
                self?.updateStatus()
            }
            .store(in: &cancellables)
        document.$annotations
            .sink { [weak self] list in
                self?.canvas.annotations = list
                self?.syncOptions(annotations: list)
            }
            .store(in: &cancellables)
        document.$selectedAnnotationIDs
            .sink { [weak self] ids in
                guard let self else { return }
                self.canvas.selectedAnnotationIDs = ids
                self.syncOptions(selectedIDs: ids)
            }
            .store(in: &cancellables)
        ribbonModel.selectedID = activeTool.descriptor.id
        ribbonModel.onSelect = { [weak self] descriptor in self?.ribbonToolClicked(descriptor) }
        ribbonModel.onTab = { [weak self] tab in self?.selectTab(tab) }
        ribbonModel.onAction = { [weak self] action in self?.performRibbonAction(action) }
        inspector.stamps.onPick = { [weak self] in self?.selectTool(id: EditorToolRegistry.stamp.id) }
        inspector.beautify.onChoosePicture = { [weak self] in self?.chooseBeautifyPicture() }
        inspector.beautify.onPictureURL = { [weak self] url in self?.importBeautifyPicture(url) }
        inspector.autoRedact.readingOptions = { [weak self] in self?.textOptions ?? TextReadingOptions() }
        inspector.autoRedact.changed = { [weak self] in
            self?.canvas.needsDisplay = true
            self?.syncOptions()
        }
        (tools.first { $0 is AutoRedactTool } as? AutoRedactTool)?.model = inspector.autoRedact
        (tools.first { $0 is CutoutTool } as? CutoutTool)?.model = inspector.removeBackground
        inspector.removeBackground.onRequestPick = { [weak self] in self?.selectTool(id: EditorToolRegistry.pickColor.id) }
        inspector.removeBackground.onPreviewChanged = { [weak self] in
            guard let self else { return }
            let model = self.inspector.removeBackground
            if let preview = model.shownImage {
                // The preview keeps the photo's size, so skip the refit and the scan for see-through pixels.
                self.shownImage = preview
                self.canvas.replaceImage(preview, hasTransparency: model.fill == .transparent)
            } else {
                self.show(self.document.displayImage)
            }
        }
        inspector.autoRedact.onHidden = { [weak self] count in
            ToastView.show("Hid \(count) item\(count == 1 ? "" : "s"). Press ⌘Z to undo", symbol: "eye.slash", in: self?.view.window)
        }
        inspector.adjust.$comparing.dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] comparing in
                guard let self else { return }
                self.show(comparing ? self.document.workingImage.cgImage : self.document.displayImage)
            }.store(in: &cancellables)
        document.$beautify.receive(on: DispatchQueue.main).sink { [weak self] style in self?.ribbonModel.beautifyOn = style != nil }.store(in: &cancellables)
        inspector.removeBackground.onDone = { [weak self] message in ToastView.show(message, symbol: "person.crop.circle.badge.minus", in: self?.view.window) }
        optionsModel.onMeasureUnit = { [weak self] unit in self?.setMeasureUnit(unit) }
        optionsModel.onSetScale = { [weak self] in self?.beginCalibration() }
        calibratedScale = document.measurementScale.unit == .px || document.measurementScale.isEstimate ? nil : document.measurementScale
        updateModeViews()
        optionsModel.onStyleEdited = { [weak self] style in self?.styleEdited(style) }
        optionsModel.onAction = { [weak self] action in self?.perform(action) }
        optionsModel.onAreaFillColor = { [weak self] color in self?.setBucketColor(color) }
        optionsModel.onRecentColor = { [weak self] color in self?.pickedColor(color, remember: false) }
        syncOptions()

        settings?.changes
            .filter { $0 == "editor.showSelectionSize" }
            .sink { [weak self] _ in self?.canvas.showSelectionSize = self?.settings?.bool("editor.showSelectionSize") ?? true }
            .store(in: &cancellables)

        document.$workingImage
            .dropFirst()
            .sink { [weak self] image in
                guard let self else { return }
                let adjustments = self.document.adjustments
                self.show(adjustments.isIdentity ? image.cgImage : adjustments.apply(to: image.cgImage))
            }
            .store(in: &cancellables)
        // An adjustment shows on the picture as the slider moves (the passed value is the new one).
        adjustRenderer.onResult = { [weak self] image in
            guard let self, let image, !self.inspector.adjust.comparing else { return }
            self.show(image, keepingTransparency: true)
        }
        document.$adjustments
            .dropFirst()
            .sink { [weak self] adjustments in
                guard let self else { return }
                let base = self.document.workingImage.cgImage
                if adjustments.isIdentity { self.adjustRenderer.cancel(); self.show(base, keepingTransparency: true); return }
                // Drawn away from the main thread, newest request only, so a slider never stutters.
                self.adjustRenderer.submit { adjustments.apply(to: base) }
            }
            .store(in: &cancellables)
        // The Beautify preview follows every change that shows in the finished picture.
        document.$beautify.map { _ in () }
            .merge(with: document.$adjustments.map { _ in () }, document.$annotations.map { _ in () }, document.$workingImage.map { _ in () })
            .debounce(for: .milliseconds(30), scheduler: DispatchQueue.main)
            .sink { [weak self] in self?.refreshBeautifyPreview() }
            .store(in: &cancellables)
        document.$annotations.map { _ in () }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.inspector.autoRedact.syncAfterHistoryChange() }
            .store(in: &cancellables)
        document.$measurementScale
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.syncOptions() }
            .store(in: &cancellables)

        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(zoomChanged), name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(canvas)      // so tool keys and Esc work straight away
    }

    // MARK: Tools

    /// A new picture opens fully selected (when the Rectangle Select tool is the one in use and the setting is on), so its
    /// corners and edges can be dragged straight away.
    private func selectWholePictureIfWanted() {
        guard document.startsWithFullSelection, document.selection == nil,
              activeTool.descriptor.id == EditorToolRegistry.rectangleSelect.id,
              settings?.bool("editor.selectAllOnOpen") ?? true else { return }
        document.selectAll()
    }

    // MARK: Leaving a tool, and the selected area

    /// Esc arriving through the responder chain (when focus is not on the canvas): the same as Esc on the canvas.
    override func cancelOperation(_ sender: Any?) {
        if activeTool.descriptor.kind == .draw, document.selectedAnnotationIDs.isEmpty { leaveCurrentTool(); return }
        if !document.selectedAnnotationIDs.isEmpty { document.clearAnnotationSelection(); return }
        if document.selection != nil { document.clearSelection() }
    }

    /// What the tests use: a key press on the canvas.
    func simulateKey(_ keyCode: UInt16) {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: view.window?.windowNumber ?? 0,
                                           context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: keyCode) else { return }
        canvas.keyDown(with: event)
    }
    var canvasHasFocus: Bool { view.window?.firstResponder === canvas }

    /// A click on a tool in the ribbon. Like in any editor: it picks the tool, and clicking the tool that is already picked puts it
    /// down again, back to the starting tool (the same place Esc goes). Select, Area and Lasso are the starting tools themselves,
    /// so clicking them again changes nothing.
    func ribbonToolClicked(_ descriptor: EditorToolDescriptor) {
        guard descriptor.id == activeTool.descriptor.id, tab != .beautify, canPutDown(activeTool) else { selectTool(id: descriptor.id); return }
        leaveCurrentTool()
    }

    /// Whether clicking the active tool again may switch it off. Not for the selection tools, and not while Remove Background has
    /// a cut-out in progress (switching away would throw the work away; Esc and its own buttons are the ways out).
    private func canPutDown(_ tool: any EditorTool) -> Bool {
        if EditorToolRegistry.pinned.contains(where: { $0.id == tool.descriptor.id }) { return false }
        if tool is CutoutTool, inspector.removeBackground.isEditing || inspector.removeBackground.isPicking { return false }
        return true
    }

    /// Esc in a drawing tool: back to the tool images open with (Rectangle Select unless Settings says otherwise).
    func leaveCurrentTool() {
        let preferred = settings?.string("editor.defaultTool") ?? EditorToolRegistry.defaultToolID
        let target = tools.first { $0.descriptor.id == preferred } ?? tools.first { $0.descriptor.id == EditorToolRegistry.defaultToolID }
        guard let target, target !== activeTool else { return }
        selectTool(id: target.descriptor.id)
    }

    /// Delete the selected area: those pixels become transparent, and the area stays selected so it can be filled next.
    func eraseArea() {
        guard document.selection != nil, document.eraseSelection() else { return }
        ToastView.show("Area deleted. Choose a color next to Fill to paint it", symbol: "trash", in: view.window)
    }

    /// Paint the selected area with the Paint Bucket's colour (shown next to the Fill button). Transparent erases it.
    func fillArea() {
        guard document.selection != nil else { return }
        let color = bucketStyle().strokeColor
        if color.alpha == 0 { _ = document.eraseSelection(); return }
        _ = document.fillSelection(with: RGBAColor(red: color.red, green: color.green, blue: color.blue, alpha: 1))
    }

    private func bucketStyle() -> AnnotationStyle {
        // The area bar shows this whatever tool is in use, so it must cope with a store that lacks the bucket's settings.
        let key = ToolStyleSetting.id(EditorToolRegistry.fill, .stroke)
        let stored = settings.flatMap { $0.registry.definition(for: key) == nil ? nil : $0 }
        var style = ToolStyleSetting.style(for: EditorToolRegistry.fill, settings: stored)
        if stored == nil, let bucketColor { style.strokeColor = bucketColor }
        return style
    }

    private func setBucketColor(_ color: RGBAColor) {
        var style = bucketStyle()
        style.strokeColor = color
        if settings?.registry.definition(for: ToolStyleSetting.id(EditorToolRegistry.fill, .stroke)) != nil {
            ToolStyleSetting.save(style, for: EditorToolRegistry.fill, settings: settings)
        }
        bucketColor = color
        syncOptions()
    }

    // MARK: Text in the picture (OCR)

    /// A saved choice, or the fallback when there is no store (tests) or it lacks the setting.
    private func stored<T>(_ id: String, _ read: (SettingsStore) -> T, otherwise: T) -> T {
        guard let settings, settings.registry.definition(for: id) != nil else { return otherwise }
        return read(settings)
    }

    var textOptions: TextReadingOptions {
        let language = stored(TextReadingSetting.language, { $0.string(TextReadingSetting.language) }, otherwise: "")
        return TextReadingOptions(language: language.isEmpty ? nil : language,
                                  correctsSpelling: stored(TextReadingSetting.correctsSpelling, { $0.bool(TextReadingSetting.correctsSpelling) }, otherwise: false))
    }

    var keepsLineBreaks: Bool {
        stored(TextReadingSetting.keepsLineBreaks, { $0.bool(TextReadingSetting.keepsLineBreaks) }, otherwise: true)
    }

    /// Presents the text for editing. Set by the window; without one, the text is not shown.
    var onShowText: ((String) -> Void)?

    private var textTool: ExtractTextTool? { activeTool as? ExtractTextTool }

    private func refreshTextTool() {
        guard let textTool, let context = canvas.toolContext?() else { return }
        textTool.prepare(context: context)
    }

    /// Reads the text of the selected area, or of the whole picture when nothing is selected, as the picture looks now.
    func readText() async -> String {
        let image = document.flattenedImage().cgImage
        var area = document.selection
        if case .rect(let rect)? = area, rect.integral == document.imageBounds { area = nil }
        let (options, chosen, keeps) = (textOptions, area, keepsLineBreaks)
        return await Task.detached(priority: .userInitiated) {
            let text = TextLayout.text(from: VisiblePicture.words(in: image, area: chosen, options: options), keepsLineBreaks: keeps)
            let codes = CodeReader.codes(in: image).filter { code in
                guard let chosen else { return true }
                return chosen.bounds.contains(CGPoint(x: code.rect.midX, y: code.rect.midY))
            }
            return CodeReader.combined(text: text, codes: codes)
        }.value
    }

    /// The menu commands and the "Copy Text" button: read, then copy or show.
    func extractText(show: Bool) {
        ToastView.show("Reading the text", symbol: "doc.text.viewfinder", in: view.window)
        Task {
            let text = await readText()
            if show, !text.isEmpty { onShowText?(text) } else { copyText(text) }
        }
    }

    /// Erases every line of text in the picture and writes its translation in the same place, as one undoable step.
    /// Returns true when something was changed.
    func replaceTextWithTranslation(using model: TranslationModel) async -> Bool {
        let picture = document.flattenedImage()
        let (image, options) = (picture.cgImage, textOptions)
        let lines = await Task.detached(priority: .userInitiated) {
            TranslationOverlay.lines(from: VisiblePicture.words(in: image, area: nil, options: options))
        }.value
        guard !lines.isEmpty else { ToastView.show("No text to replace", symbol: "character.bubble", in: view.window); return false }
        do {
            let translated = try await model.translateLines(lines.map(\.text))
            let made = TranslationOverlay.annotations(lines: lines, translations: translated, backdrop: image)
            guard document.addAnnotations(made, name: "Translate Text") else {
                ToastView.show("Nothing needed translating", symbol: "character.bubble", in: view.window)
                return false
            }
            ToastView.show("Text replaced with \(model.name(of: model.target))", symbol: "character.bubble", in: view.window)
            return true
        } catch is CancellationError {
            return false
        } catch {
            ToastView.show(TranslationModel.describe(error), symbol: "exclamationmark.triangle", in: view.window)
            return false
        }
    }

    /// The whole picture, as it looks now, as a PDF with selectable text.
    func searchablePDF() async -> Data? {
        let picture = document.flattenedImage()
        let (image, scale, options) = (picture.cgImage, picture.scale, textOptions)
        return await Task.detached(priority: .userInitiated) {
            SearchablePDF.data(image: image, words: TextDetector.words(in: image, options: options), scale: scale)
        }.value
    }

    /// Asks the window to save a searchable PDF. Set by the window.
    var onSavePDF: (() -> Void)?

    /// Extract Text asked to copy what the user clicked or boxed.
    func recognizedText(_ text: String) { copyText(text) }

    func copyText(_ text: String) {
        guard !text.isEmpty else {
            let why = textOptions.language.flatMap { TesseractEngine.missingMessage(for: $0) }
            ToastView.show(why ?? "No text found there", symbol: "doc.text.magnifyingglass", in: view.window)
            return                                                    // the clipboard keeps what it had
        }
        colorPasteboard.clearContents()
        colorPasteboard.setString(text, forType: .string)
        ToastView.show("Copied \(TextLayout.wordCount(text))", symbol: "doc.on.doc", in: view.window)
    }

    // MARK: Picked colours

    /// What the tests look at.
    var activeToolID: String { activeTool.descriptor.id }
    var optionsStyle: AnnotationStyle { optionsModel.style }
    var currentStyle: AnnotationStyle { currentToolStyle() }
    var shownPickedColor: RGBAColor? { optionsModel.picked }
    var shownAreaFillColor: RGBAColor { optionsModel.areaFillColor }
    func simulateOptionPick(_ color: RGBAColor) { canvas.onPickColor?(color) }
    func simulatePointer(at point: CGPoint) { canvas.handlePointerMoved(to: point) }
    func simulateAction(_ action: ToolOptionsModel.ObjectAction) { perform(action) }
    func simulateAreaFillColor(_ color: RGBAColor) { optionsModel.onAreaFillColor?(color) }

    /// Pick Color picked a colour. It is only shown (with its values); nothing else changes until the user chooses what to
    /// do with it in the bar.
    func pickedColor(_ color: RGBAColor) { pickedColor(color, remember: true) }

    private func pickedColor(_ color: RGBAColor, remember: Bool) {
        // Borrowed by Remove Background: the color goes behind the subject, and the cut-out carries on.
        if inspector.removeBackground.takePicked(color) {
            ToastView.show("Behind the subject: \(ColorText.hex(RGBAColor(red: color.red, green: color.green, blue: color.blue, alpha: 1)))", symbol: "eyedropper", in: view.window)
            selectTool(id: EditorToolRegistry.removeBackground.id)
            return
        }
        let opaque = RGBAColor(red: color.red, green: color.green, blue: color.blue, alpha: 1)
        lastPicked = opaque
        if remember { RecentColors.add(opaque) }
        syncOptions()
    }

    private func copyColor(_ text: String) {
        colorPasteboard.clearContents()
        colorPasteboard.setString(text, forType: .string)
        ToastView.show("Copied \(text)", symbol: "doc.on.doc", in: view.window)
    }

    /// With an area selected the picked colour paints that area right away; otherwise it arms the Paint Bucket.
    private func fillWithPickedColor() {
        guard let color = lastPicked else { return }
        setBucketColor(color)
        if case .rect(let area)? = document.selection, area != document.imageBounds {
            fillArea()
            ToastView.show("Filled with \(ColorText.hex(color))", symbol: "paintbrush.fill", in: view.window)
        } else if case .freehand? = document.selection {
            fillArea()
            ToastView.show("Filled with \(ColorText.hex(color))", symbol: "paintbrush.fill", in: view.window)
        } else {
            selectTool(id: EditorToolRegistry.fill.id)
        }
    }

    /// Option-click inside a colour tool: the picked colour becomes that tool's own colour.
    private func applyPickedColor(_ picked: RGBAColor) {
        let color = RGBAColor(red: picked.red, green: picked.green, blue: picked.blue, alpha: 1)
        optionsModel.edit { $0.strokeColor = color }
        ToastView.show("Picked \(ColorText.hex(color))", symbol: "eyedropper", in: view.window)
    }

    /// Chooses a tool, opening the tab it lives in. (From the Beautify tab, any tool takes you back to editing.)
    func selectTool(id: String) {
        if let owner = EditorToolRegistry.tab(containing: id) {
            if owner != tab { setTab(owner) }
        } else if tab == .beautify {
            setTab(.annotate)
        }
        activateTool(id: id)
    }

    private func activateTool(id: String) {
        finishTextEditing()
        guard let tool = tools.first(where: { $0.descriptor.id == id }), tool !== activeTool else { updateModeViews(); return }
        // Pick Color during a cut-out is a short detour (to choose the backdrop), not the end of the session. Anything else ends it.
        let cutout = inspector.removeBackground
        if id == EditorToolRegistry.pickColor.id, activeTool is CutoutTool, cutout.isEditing {
            cutout.beginPickQuietly()
            ToastView.show("Click a color in the picture to put behind the subject. Press Esc to go back", symbol: "eyedropper", in: view.window)
        } else if cutout.isPicking, id != EditorToolRegistry.removeBackground.id {
            if id == EditorToolRegistry.pointer.id || id == (settings?.string("editor.defaultTool") ?? "") {
                cutout.endPick(); activateTool(id: EditorToolRegistry.removeBackground.id); return       // Esc: back to the cut-out
            }
            cutout.cancel()
        }
        activeTool.deactivate()
        // The whole-picture selection a new picture opens with is only for Rectangle Select: other tools start clean.
        if tool.descriptor.id != EditorToolRegistry.rectangleSelect.id, case .rect(let area)? = document.selection, area == document.imageBounds {
            document.clearSelection()
        }
        activeTool = tool
        canvas.activeTool = tool
        ribbonModel.selectedID = tool.descriptor.id
        onToolChanged?(tool.descriptor)
        if let overlay = tool as? OverlayTool, let context = canvas.toolContext?() { overlay.prepare(context: context) }   // e.g. start reading the text
        syncOptions()
        updateModeViews()
        canvas.needsDisplay = true
        // Clicking a button in the ribbon leaves keyboard focus on the ribbon; give it back to the picture, so Esc, Delete and the
        // tool shortcut keys reach the canvas straight away.
        if let window = view.window, window.firstResponder !== canvas { window.makeFirstResponder(canvas) }
    }

    // MARK: Tabs, inspector and the Beautify preview

    private func setTab(_ new: EditorTab) {
        guard new != tab else { return }
        tab = new
        ribbonModel.tab = new
        updateModeViews()
    }

    /// A tab was clicked: open it with its first tool (a pinned tool such as Select stays as it is).
    func selectTab(_ new: EditorTab) {
        guard new != tab else { return }
        finishTextEditing()
        let old = tab
        if new == .beautify {
            // Beautify is a detour: remember what was being done, so coming back picks up where it was left.
            beautifyReturn = (activeTool.descriptor.id, document.selectedAnnotationIDs)
        }
        setTab(new)
        // A tab never arms a drawing tool by itself (a stray click would draw). The tool in use stays if this tab has it; otherwise
        // Select takes over, and the options bar says what to do next.
        let id = activeTool.descriptor.id
        let stays = EditorToolRegistry.pinned.contains { $0.id == id } || EditorToolRegistry.tab(containing: id) == new
        if new == .beautify { document.clearAnnotationSelection(); activateTool(id: EditorToolRegistry.pointer.id); offerDefaultLook() }
        else if old == .beautify, let back = beautifyReturn,
                EditorToolRegistry.pinned.contains(where: { $0.id == back.toolID }) || EditorToolRegistry.tab(containing: back.toolID) == new {
            activateTool(id: back.toolID)
            document.selectAnnotations(back.selection)
        } else if !stays { activateTool(id: EditorToolRegistry.pointer.id) }
        if old == .beautify { beautifyReturn = nil }
        syncOptions()
        if let window = view.window { window.makeFirstResponder(canvas) }
    }

    /// The first time Beautify is opened on a plain picture, it starts with the Clean look, so there is something to see and tune.
    private func offerDefaultLook() {
        guard document.beautify == nil, !inspector.beautify.offeredDefaultLook else { return }
        inspector.beautify.offeredDefaultLook = true
        inspector.beautify.apply(look: BeautifyStyle.looks[1])
        ToastView.show("Added the Clean look. Choose another, or Plain to remove it", symbol: "sparkles", in: view.window)
    }

    /// The inspector's SwiftUI view exists only while a panel is showing, so a plain editing session holds none of its memory.
    private func setInspectorVisible(_ visible: Bool) {
        NSLayoutConstraint.deactivate([scrollTrailingToWindow, scrollTrailingToInspector].compactMap { $0 })
        NSLayoutConstraint.deactivate(inspectorConstraints)
        inspectorConstraints = []
        scrollTrailingToInspector = nil
        guard visible, let container = scrollView.superview, let options = optionsAnchorView else {
            inspectorHost?.removeFromSuperview()
            inspectorHost = nil
            scrollTrailingToWindow?.isActive = true
            return
        }
        let host: NSHostingView<InspectorView>
        if let existing = inspectorHost { host = existing } else {
            host = NSHostingView(rootView: InspectorView(state: inspector))
            host.translatesAutoresizingMaskIntoConstraints = false
            host.sizingOptions = []
            container.addSubview(host, positioned: .above, relativeTo: scrollView)
            inspectorHost = host
        }
        let toInspector = scrollView.trailingAnchor.constraint(equalTo: host.leadingAnchor)
        scrollTrailingToInspector = toInspector
        inspectorConstraints = [
            host.topAnchor.constraint(equalTo: options.bottomAnchor),
            host.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            host.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            host.widthAnchor.constraint(equalToConstant: InspectorView.width),
            toInspector,
        ]
        NSLayoutConstraint.activate(inspectorConstraints)
    }

    /// Shows the panel the active tool or tab wants, and the picture or its Beautify preview.
    private func updateModeViews() {
        let beautifying = tab == .beautify
        let panel: InspectorPanel? = beautifying ? .beautify : activeTool.descriptor.inspector
        inspector.panel = panel
        setInspectorVisible(panel != nil)
        scrollView.isHidden = beautifying
        zoomHostView?.isHidden = beautifying
        beautifyPreview.isHidden = !beautifying
        if !beautifying { beautifyPreview.clear() }
        syncOptions()
        if beautifying {
            objectBar?.isHidden = true
            let first = document.exportImage().cgImage                      // at once, so the tab never opens empty
            beautifyPreview.show(first)
            statusLabel.stringValue = "Result \(first.width) × \(first.height) px"
            refreshBeautifyPreview()
        } else { updateObjectBar(); updateStatus() }
        if !beautifying, let window = view.window, window.firstResponder !== canvas, textEditor == nil { window.makeFirstResponder(canvas) }
    }

    /// Renders the finished picture (adjustments, annotations, background and frame) away from the main thread and shows it.
    private func refreshBeautifyPreview() {
        guard tab == .beautify else { return }
        let snapshot = document.exportSnapshot()
        let token = UUID()
        previewToken = token
        Task.detached(priority: .userInitiated) {
            let result = snapshot.exported()
            await MainActor.run { [weak self] in
                guard let self, self.previewToken == token, self.tab == .beautify else { return }
                self.beautifyPreview.show(result.cgImage)
                self.statusLabel.stringValue = "Result \(result.cgImage.width) × \(result.cgImage.height) px"
            }
        }
    }

    private func chooseBeautifyPicture() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.message = "Choose a picture to use as the background."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importBeautifyPicture(url)
    }

    private func importBeautifyPicture(_ url: URL) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 3200,
                kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else { return }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(destination, thumb, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return }
        inspector.beautify.setPicture(data as Data)
    }

    /// A ribbon button that acts once: rotate, flip, crop, resize.
    func performRibbonAction(_ action: RibbonAction) {
        finishTextEditing()
        if action.id == "crop" {
            guard let area = document.selection, area.bounds.integral != document.imageBounds else {
                ToastView.show("Drag an area with Area or Lasso first, then Crop", symbol: "crop", in: view.window)
                selectTool(id: EditorToolRegistry.rectangleSelect.id)
                return
            }
        }
        NSApp.sendAction(Selector(action.selector), to: nil, from: view)
        if !action.confirmation.isEmpty { ToastView.show(action.confirmation, in: view.window) }
        if let window = view.window, window.attachedSheet == nil { window.makeFirstResponder(canvas) }
    }

    // MARK: Measure

    /// Changes the unit every measurement reads in, live. With no calibration yet the scale is an estimate from the screen's
    /// resolution (marked "≈"); once Set scale has measured something real, units convert exactly from that.
    private func setMeasureUnit(_ unit: MeasureUnit) {
        // Measurements are selected: change just those, each from its own scale, and leave the default for new lines alone.
        let chosen = document.selectedAnnotations.filter { $0.shape is MeasureShape }
        if !chosen.isEmpty {
            var groups: [(MeasurementScale, [UUID])] = []
            for annotation in chosen {
                let own = (annotation.shape as! MeasureShape).scale
                let scale: MeasurementScale
                if unit == .px { scale = .pixels }
                else if own.unit != .px { scale = own.converted(to: unit) }
                else if let base = calibratedScale { scale = base.converted(to: unit) }
                else { scale = .estimated(unit: unit, pixelsPerPoint: Double(document.workingImage.scale)) }
                if let i = groups.firstIndex(where: { $0.0 == scale }) { groups[i].1.append(annotation.id) } else { groups.append((scale, [annotation.id])) }
            }
            for (scale, ids) in groups { document.setMeasurementScale(scale, updating: ids, changesDefault: false) }
            return
        }
        if unit == .px { document.setMeasurementScale(.pixels); return }
        let scale: MeasurementScale
        if let base = calibratedScale {
            scale = base.converted(to: unit)
            calibratedScale = scale
        } else {
            scale = .estimated(unit: unit, pixelsPerPoint: Double(document.workingImage.scale))
        }
        document.setMeasurementScale(scale)
    }

    private func beginCalibration() {
        guard let tool = tools.first(where: { $0 is MeasureTool }) as? MeasureTool else { return }
        tool.calibrating = true
        ToastView.show("Drag over something of known size", symbol: "ruler", in: view.window)
        syncOptions()
    }

    /// The calibration stroke is `pixels` long: ask how long that really is.
    func calibrationMeasured(pixels: Double) {
        syncOptions()
        guard let window = view.window else { return }
        let alert = NSAlert()
        alert.messageText = "How long is that in real life?"
        alert.informativeText = "You measured \(Int(pixels.rounded())) pixels. Say what it really is, and every measurement will read in that unit."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 110, height: 24))
        field.placeholderString = "e.g. 85.6"
        let unit = NSPopUpButton(frame: NSRect(x: 118, y: -2, width: 80, height: 26), pullsDown: false)
        for candidate in MeasureUnit.allCases where candidate != .px { unit.addItem(withTitle: candidate.title) }
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 26))
        accessory.addSubview(field); accessory.addSubview(unit)
        alert.accessoryView = accessory
        alert.addButton(withTitle: "Set Scale")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            let text = field.stringValue.replacingOccurrences(of: ",", with: ".")
            guard let length = Double(text), let chosen = MeasureUnit(rawValue: unit.titleOfSelectedItem ?? "mm"),
                  let scale = MeasurementScale.calibrated(pixels: pixels, length: length, unit: chosen) else {
                ToastView.show("Enter a length greater than zero", symbol: "exclamationmark.triangle", in: window)
                return
            }
            self.calibratedScale = scale
            self.document.setMeasurementScale(scale)
            ToastView.show("Scale set: \(scale.label(forPixels: pixels))", symbol: "ruler", in: window)
        }
    }

    var canvasForTests: CanvasView { canvas }
    var optionsModelForTests: ToolOptionsModel { optionsModel }
    var activeToolForTests: any EditorTool { activeTool }
    /// Selects every object on the picture (⌘A while working with objects).
    @discardableResult
    func selectAllObjects() -> Bool {
        guard !document.annotations.isEmpty else { return false }
        document.selectAnnotations(document.annotations.map(\.id))
        return true
    }
    /// ⌘A means "all objects" for the tools that work with objects, and "the whole picture" for the area tools.
    var selectAllMeansObjects: Bool { activeTool.descriptor.kind != .pixelSelection && !document.annotations.isEmpty }

    func finishTextEditingForTests() { finishTextEditing() }
    func undoForTests() { document.undo() }
    func simulateMeasureUnit(_ unit: MeasureUnit) { setMeasureUnit(unit) }
    var ribbonIsShowingBeautifyDot: Bool { ribbonModel.beautifyOn }
    var currentStamp: StampContent { inspector.stamps.selected }

    // MARK: Inline text editing

    func editText(annotationID: UUID?, rect: CGRect, text: String, style: AnnotationStyle, kind: TextEditKind) {
        finishTextEditing()
        var padding = NSSize(width: TextRenderer.padding, height: TextRenderer.padding)
        var textColor = style.strokeColor
        if case .callout(let oval, _) = kind {                // bubbles: their own text color and roomier padding
            let pad = CalloutShape.padding(oval: oval, in: rect)
            padding = NSSize(width: pad.width, height: pad.height)
            textColor = style.textColor
        }
        let pad = padding.height
        var font = NSFont(name: style.fontName, size: CGFloat(style.fontSize)) ?? .systemFont(ofSize: CGFloat(style.fontSize))
        if style.bold { font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask) }
        if style.italic { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }

        let field = NSTextView(frame: NSRect(x: rect.minX, y: rect.minY, width: rect.width, height: max(rect.height, font.boundingRectForFont.height + 2 * pad)))
        field.font = font
        field.textColor = NSColor(srgbRed: textColor.red, green: textColor.green, blue: textColor.blue, alpha: 1)
        field.insertionPointColor = field.textColor ?? .black
        field.alignment = style.alignment == .center ? .center : (style.alignment == .right ? .right : .left)
        field.drawsBackground = true
        field.backgroundColor = style.fillColor.alpha > 0
            ? NSColor(srgbRed: style.fillColor.red, green: style.fillColor.green, blue: style.fillColor.blue, alpha: style.fillColor.alpha)
            : NSColor(white: 0.5, alpha: 0.15)                       // a faint tint so an empty box is visible
        field.textContainerInset = padding
        field.textContainer?.lineFragmentPadding = 0
        field.textContainer?.widthTracksTextView = true
        field.isRichText = false
        field.allowsUndo = true
        field.isVerticallyResizable = true
        field.isHorizontallyResizable = false
        field.autoresizingMask = []
        field.delegate = self
        field.string = text
        field.wantsLayer = true
        field.layer?.borderColor = NSColor.systemBlue.cgColor
        field.layer?.borderWidth = 1 / max(scrollView.magnification, 0.01)

        textEditor = (field, annotationID, rect, style, kind)
        updateObjectBar()
        canvas.hiddenAnnotationIDs = annotationID.map { [$0] } ?? []
        canvas.addSubview(field)
        view.window?.makeFirstResponder(field)
        field.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
    }

    /// Turns what was typed into (or back into) a text annotation, then removes the editor.
    func finishTextEditing() {
        guard let editor = textEditor else { return }
        textEditor = nil                                  // first, so losing focus below cannot finish twice
        defer { updateObjectBar() }
        let content = editor.view.string
        editor.view.removeFromSuperview()
        canvas.hiddenAnnotationIDs = []
        view.window?.makeFirstResponder(canvas)

        let isEmpty = content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if let id = editor.annotationID, let existing = document.annotation(withID: id) {
            if isEmpty {
                document.removeAnnotations(ids: [id])
            } else if let bubble = existing.shape as? CalloutShape {
                // Same bubble, new text: the body grows to fit it and the tail stays where it was aimed.
                let box = CalloutShape.fittingRect(origin: editor.rect.origin, width: editor.rect.width, text: content, style: existing.style, oval: bubble.oval)
                let updated = CalloutShape(rect: box, text: content, tip: bubble.tip, oval: bubble.oval)
                document.updateAnnotations([Annotation(id: id, shape: updated, style: existing.style, rotation: existing.rotation)], name: "Edit Text")
            } else {
                let box = TextShape.fittingRect(origin: editor.rect.origin, width: editor.rect.width, text: content, style: existing.style)
                document.updateAnnotations([Annotation(id: id, shape: TextShape(rect: box, text: content), style: existing.style, rotation: existing.rotation)], name: "Edit Text")
            }
        } else if !isEmpty {
            switch editor.kind {
            case .plain:
                let box = TextShape.fittingRect(origin: editor.rect.origin, width: editor.rect.width, text: content, style: editor.style)
                document.addAnnotation(Annotation(shape: TextShape(rect: box, text: content), style: editor.style))
            case .callout(let oval, let tip):
                let box = CalloutShape.fittingRect(origin: editor.rect.origin, width: editor.rect.width, text: content, style: editor.style, oval: oval)
                // Unless aimed already, point the tail down and to the left, beneath the bubble.
                let aim = tip ?? CGPoint(x: box.minX + box.width * 0.25, y: box.maxY + max(40, box.height * 0.7))
                document.addAnnotation(Annotation(shape: CalloutShape(rect: box, text: content, tip: aim, oval: oval), style: editor.style))
            }
        }
    }

    func textDidEndEditing(_ notification: Notification) { finishTextEditing() }

    /// Esc finishes the text (keeps it); a plain Return starts a new line.
    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            finishTextEditing()
            return true
        }
        return false
    }

    // MARK: Properties bar

    /// The look new shapes get: the tool's remembered style from Settings.
    private func currentToolStyle() -> AnnotationStyle {
        var style = ToolStyleSetting.style(for: activeTool.descriptor, settings: settings)
        if settings == nil, activeTool.descriptor.id == EditorToolRegistry.fill.id, let bucketColor { style.strokeColor = bucketColor }
        return style
    }

    /// Refreshes the bar. The values passed in are the new ones; `@Published` fires before the property changes,
    /// so the document is never re-read from inside the notification.
    private func syncOptions(annotations: [Annotation]? = nil, selectedIDs: [UUID]? = nil) {
        let all = annotations ?? document.annotations
        let ids = selectedIDs ?? document.selectedAnnotationIDs
        let selected = ids.compactMap { id in all.first { $0.id == id } }
        let descriptor = activeTool.descriptor

        optionsModel.selectionCount = selected.count
        optionsModel.titles = descriptor.propertyTitles
        optionsModel.hint = nil
        if let first = selected.first {
            // Editing objects: show only what applies to the selected kinds of shape, under their usual names.
            let applicable = EditorToolRegistry.properties(forShapeTypes: Set(selected.map { $0.shape.shapeType }))
            optionsModel.properties = applicable.properties
            optionsModel.titles = applicable.titles
            optionsModel.style = first.style
            // A stamp or a number may have been resized by its handles: the Size slider shows what it really is now.
            if selected.count == 1, let real = ObjectSizing.currentSize(of: first) { optionsModel.style.fontSize = min(max(real.rounded(), 8), 200) }
            optionsModel.title = selected.count == 1 ? "Selected" : "\(selected.count) selected"
        } else if descriptor.kind == .draw {
            optionsModel.properties = descriptor.styleProperties
            optionsModel.style = currentToolStyle()
            optionsModel.title = descriptor.title
        } else {
            optionsModel.properties = []
            optionsModel.title = descriptor.title
            if descriptor.kind == .object {
                optionsModel.hint = descriptor.hint.isEmpty ? "Click an object to select it. Drag to move it, or use the handles to resize." : descriptor.hint
            }
        }
        if tab == .beautify {
            optionsModel.properties = []
            optionsModel.title = "Beautify"
            optionsModel.hint = "Pick a look above, then fine-tune it on the right. It is added when you copy or save."
        } else if selected.isEmpty, descriptor.id == EditorToolRegistry.pointer.id {
            optionsModel.hint = tab.guidance
        }
        optionsModel.toolHint = selected.isEmpty && descriptor.kind == .draw ? descriptor.hint : ""
        let selectedMeasures = selected.compactMap { $0.shape as? MeasureShape }
        optionsModel.isMeasureTool = selected.isEmpty ? descriptor.id == EditorToolRegistry.measure.id : selectedMeasures.count == selected.count
        optionsModel.measureUnit = selectedMeasures.first?.scale.unit ?? document.measurementScale.unit
        optionsModel.measureIsCalibrated = calibratedScale != nil && document.measurementScale.isEstimate == false
        optionsModel.isCalibrating = (activeTool as? MeasureTool)?.calibrating ?? false
        optionsModel.toolStatus = (activeTool as? OverlayTool).flatMap { $0.statusText.isEmpty ? nil : $0.statusText }
        optionsModel.toolButton = (activeTool as? OverlayTool)?.barButton
        optionsModel.isAreaTool = descriptor.kind == .pixelSelection
        optionsModel.isPickTool = selected.isEmpty && descriptor.id == EditorToolRegistry.pickColor.id
        optionsModel.picked = lastPicked
        optionsModel.areaFillColor = bucketStyle().strokeColor
        let reader = selected.isEmpty ? textTool : nil
        optionsModel.isTextTool = reader != nil
        optionsModel.hasRecognizedText = reader?.hasText ?? false
        optionsModel.offersTransparent = selected.isEmpty ? descriptor.id == EditorToolRegistry.fill.id
            : selected.allSatisfy { $0.shape.shapeType == FillShape.typeID }
        optionsModel.areaSelection = descriptor.kind == .pixelSelection ? areaBounds(document.selection) : nil
        // The bar stays put for every tool, so the canvas does not jump when you switch tools or select.
        optionsBar?.isHidden = false
        applyOptionsHeight()
        updateObjectBar()
    }

    // MARK: Floating object bar

    /// Puts the duplicate / order / delete bar just above the selected object (below it when there is no room above), kept inside the
    /// visible part of the picture so it never scrolls out of reach. Called whenever the selection, the zoom or the layout changes.
    private func updateObjectBar() {
        guard let bar = objectBar else { return }
        let chosen = canvas.annotations.filter { canvas.selectedAnnotationIDs.contains($0.id) }
        guard !chosen.isEmpty, textEditor == nil, activeTool.descriptor.kind != .pixelSelection, view.window != nil else {
            bar.isHidden = true
            return
        }
        objectBarModel.angle = chosen.count == 1 && chosen[0].shape.supportsRotation
            ? Int((chosen[0].rotation * 180 / .pi).rounded()) : nil
        let box = chosen.dropFirst().reduce(chosen[0].visualBounds) { $0.union($1.visualBounds) }
        let object = canvas.convert(box, to: view).insetBy(dx: -12, dy: -12)
        let visible = view.convert(scrollView.bounds, from: scrollView).insetBy(dx: 8, dy: 8)
        guard visible.width > ObjectActionBar.size.width, visible.height > ObjectActionBar.size.height else { bar.isHidden = true; return }

        let size = ObjectActionBar.size
        var y = object.maxY + 6                                    // the view is not flipped: larger is higher
        if y + size.height > visible.maxY { y = object.minY - size.height - 6 }
        y = min(max(y, visible.minY + 44), visible.maxY - size.height)   // clear of the zoom control below
        let x = min(max(object.midX - size.width / 2, visible.minX), visible.maxX - size.width)
        bar.frame = NSRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
        bar.isHidden = false
    }

    /// One line normally; two when the controls do not fit the window's width.
    private func applyOptionsHeight(wraps: Bool? = nil) {
        let visible = true
        optionsHeight?.constant = visible ? ((wraps ?? optionsModel.wraps) && !optionsModel.properties.isEmpty ? Self.optionsHeightTwoLines : Self.optionsHeightOneLine) : 0
    }

    /// The user changed something in the bar: restyle the selected objects and remember it as the tool's look.
    private func styleEdited(_ style: AnnotationStyle) {
        if activeTool.descriptor.kind == .draw { ToolStyleSetting.save(style, for: activeTool.descriptor, settings: settings) }
        let selected = document.selectedAnnotations
        guard !selected.isEmpty else { return }

        var original = pendingStyleEdit?.original ?? selected
        if let pending = pendingStyleEdit {
            pending.work.cancel()
            original = pending.original
        }
        // Show the change at once; record it as one undo step when the user pauses.
        var changed = selected
        for index in changed.indices {
            var look = style
            // Properties this tool does not offer keep each object's own value.
            let offered = Set(optionsModel.properties)
            if !offered.contains(.stroke) { look.strokeColor = changed[index].style.strokeColor }
            if !offered.contains(.fill) { look.fillColor = changed[index].style.fillColor }
            if !offered.contains(.width) { look.lineWidth = changed[index].style.lineWidth }
            if !offered.contains(.opacity) { look.opacity = changed[index].style.opacity }
            if !offered.contains(.dash) { look.dash = changed[index].style.dash }
            if !offered.contains(.cornerRadius) { look.cornerRadius = changed[index].style.cornerRadius }
            if !offered.contains(.fontName) { look.fontName = changed[index].style.fontName }
            if !offered.contains(.fontSize) { look.fontSize = changed[index].style.fontSize }
            if !offered.contains(.bold) { look.bold = changed[index].style.bold }
            if !offered.contains(.italic) { look.italic = changed[index].style.italic }
            if !offered.contains(.alignment) { look.alignment = changed[index].style.alignment }
            if !offered.contains(.strength) && !offered.contains(.zoom) { look.strength = changed[index].style.strength }
            if !offered.contains(.textColor) { look.textColor = changed[index].style.textColor }
            if !offered.contains(.startHead) { look.startHead = changed[index].style.startHead }
            if !offered.contains(.endHead) { look.endHead = changed[index].style.endHead }
            let sizeChanged = look.fontSize != changed[index].style.fontSize
            changed[index].style = look
            // "Size" must change the object itself: a stamp's side, a number's circle, the room text needs.
            if sizeChanged, offered.contains(.fontSize) { changed[index] = ObjectSizing.refit(changed[index]) }
        }
        document.previewAnnotations(changed)

        let work = DispatchWorkItem { [weak self] in
            guard let self, let pending = self.pendingStyleEdit else { return }
            self.pendingStyleEdit = nil
            self.document.commitAnnotationEdit(from: pending.original, name: "Change Style")
        }
        pendingStyleEdit = (original, work)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    /// The selected area's bounding box, or nil.
    private func areaBounds(_ selection: EditorSelection?) -> CGRect? {
        guard let sel = selection else { return nil }
        switch sel {
        case .rect(let r): return r.integral
        default: return sel.bounds.integral
        }
    }

    private func perform(_ action: ToolOptionsModel.ObjectAction) {
        let ids = document.selectedAnnotationIDs
        switch action {
        case .duplicate: document.duplicateAnnotations(ids: ids)
        case .delete: document.removeAnnotations(ids: ids)
        case .crop: NSApp.sendAction(NSSelectorFromString("cropToSelection:"), to: nil, from: nil)
        case .copyArea: NSApp.sendAction(NSSelectorFromString("copyImage:"), to: nil, from: nil)
        case .deselectArea: document.clearSelection()
        case .selectAllArea: document.selectAll()
        case .eraseArea: eraseArea()
        case .fillArea: fillArea()
        case .copyAllText: if let textTool, textTool.hasText { copyText(textTool.allText(keepsLineBreaks: keepsLineBreaks)) }
        case .showText: if let textTool, textTool.hasText { onShowText?(textTool.allText(keepsLineBreaks: keepsLineBreaks)) }
        case .copyAreaText: extractText(show: false)
        case .savePDF: onSavePDF?()
        case .copyHex: if let color = lastPicked { copyColor(ColorText.hex(color)) }
        case .copyRGB: if let color = lastPicked { copyColor(ColorText.rgb(color)) }
        case .fillWithPicked: fillWithPickedColor()
        case .pickFromScreen: ScreenColorSampler.pick { [weak self] color in self?.pickedColor(color) }
        case .toolButton:
            if let overlay = activeTool as? OverlayTool, let context = canvas.toolContext?() { overlay.pressBarButton(context: context) }
        case .bringToFront: document.reorderAnnotations(ids: ids, .toFront)
        case .sendToBack: document.reorderAnnotations(ids: ids, .toBack)
        }
    }

    @discardableResult
    private func selectTool(key: String) -> Bool {
        // "⇧m" is Shift+M (Measure); plain "m" is Magnify. A Shift+letter with no tool of its own acts like the plain letter.
        let plain = key.hasPrefix("⇧") ? String(key.dropFirst()) : key
        guard !key.isEmpty, let tool = tools.first(where: { $0.descriptor.key == key }) ?? tools.first(where: { $0.descriptor.key == plain && !plain.isEmpty }) else { return false }
        selectTool(id: tool.descriptor.id)
        return true
    }

    private func cycleTool(backwards: Bool) {
        guard let index = tools.firstIndex(where: { $0 === activeTool }) else { return }
        let next = (index + (backwards ? tools.count - 1 : 1)) % tools.count
        selectTool(id: tools[next].descriptor.id)
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        if !didInitialFit, scrollView.contentSize.width > 50 {
            didInitialFit = true
            scrollView.zoomToFit()
        }
        updateObjectBar()
    }

    private func show(_ image: CGImage, keepingTransparency: Bool = false) {
        let size = CGSize(width: image.width, height: image.height)
        shownImage = image
        if keepingTransparency { canvas.replaceImageKeepingTransparency(image) } else { canvas.image = image }
        if didInitialFit && size != lastPixelSize { scrollView.zoomToFit() }   // crop / resize / rotate: refit
        lastPixelSize = size
        updateStatus()
    }

    @objc private func zoomChanged() { updateStatus() }

    private func updateStatus() {
        guard let image = shownImage else { return }
        let selection = shownSelection
        zoomModel.percent = scrollView.zoomPercent
        var text = "\(image.width) × \(image.height) px"
        if let selection {
            let box = selection.bounds
            text += "     Selection \(Int(box.width)) × \(Int(box.height)) at \(Int(box.minX)), \(Int(box.minY))"
        }
        statusLabel.stringValue = text
    }
}


/// The picture's size, in a small rounded chip floating over the bottom-left of the canvas.
final class StatusChip: NSView {
    init(label: NSTextField) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        label.textColor = EditorTheme.muted
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
        ])
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setAccessibilityElement(false)
        viewDidChangeEffectiveAppearance()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = EditorTheme.panel.withAlphaComponent(0.88).cgColor
            layer?.borderColor = EditorTheme.border.cgColor
            layer?.borderWidth = 1
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        viewDidChangeEffectiveAppearance()
    }
}
