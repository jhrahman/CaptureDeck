import AppKit
import Combine
import CoreModels
import EditorEngine
import Foundation
import ImageIO
import Settings
import SwiftUI

/// Runs slow, blocking work (Vision) on a dispatch queue, not on Swift's small cooperative thread pool, which blocking calls would starve.
func runBlocking<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
    await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: .userInitiated).async { continuation.resume(returning: work()) }
    }
}

// MARK: - Adjust

/// The Adjust panel: sliders and presets for the whole picture. Dragging a slider shows the change live and is one undo step.
@MainActor
final class AdjustModel: ObservableObject {
    @Published private(set) var values = ImageAdjustments.none
    /// Shows the untouched picture to compare with (the canvas follows).
    @Published var comparing = false
    private let document: EditorDocument
    private var dragStart: ImageAdjustments?
    private var cancellable: AnyCancellable?

    init(document: EditorDocument) {
        self.document = document
        values = document.adjustments
        cancellable = document.$adjustments.receive(on: DispatchQueue.main).sink { [weak self] in self?.values = $0 }
    }

    var activePreset: String? { document.adjustments.matchingPreset?.name }

    /// A slider is being dragged (or typed into): show it now, and remember where it started.
    func edit(_ change: (inout ImageAdjustments) -> Void) {
        comparing = false
        if dragStart == nil { dragStart = document.adjustments }
        var new = document.adjustments
        change(&new)
        new = ImageAdjustments(brightness: new.brightness, contrast: new.contrast, saturation: new.saturation, sharpness: new.sharpness, invert: new.invert)
        document.previewAdjustments(new)
    }

    /// The slider was let go: record the whole drag as one step.
    func commit() {
        guard let start = dragStart else { return }
        dragStart = nil
        document.commitAdjustments(from: start)
    }

    func apply(_ preset: ImageAdjustments.Preset) { comparing = false; commit(); document.setAdjustments(preset.values) }
    func toggleInvert() { commit(); var new = document.adjustments; new.invert.toggle(); document.setAdjustments(new) }
    func reset() { commit(); document.setAdjustments(.none) }
}

// MARK: - Beautify

/// The Beautify panel and the Looks row. The style lives in the document (so it is saved, undone and exported); this model is the
/// view's way of editing it with a sensible starting point when it is off.
@MainActor
final class BeautifyModel: ObservableObject {
    enum BackgroundKind: Int, CaseIterable { case gradient, color, wallpaper, picture
        var title: String { ["Gradient", "Color", "Wallpaper", "Picture"][rawValue] }
    }

    @Published private(set) var style = BeautifyStyle()
    @Published private(set) var savedLooks: [SavedLook] = []
    private let document: EditorDocument
    private var dragStart: BeautifyStyle??
    private var cancellable: AnyCancellable?
    var onChoosePicture: (() -> Void)?
    var onPictureURL: ((URL) -> Void)?
    /// "Picture" was chosen but nothing has been uploaded yet: the panel shows the upload placeholder.
    @Published var awaitingPicture = false
    private var commitTask: Task<Void, Never>?
    /// Whether the default look has been offered already (the first visit to the Beautify tab).
    var offeredDefaultLook = false

    struct SavedLook: Codable, Identifiable, Equatable { var id = UUID(); var name: String; var style: BeautifyStyle }
    private static let savedKey = "editor.beautify.savedLooks"

    init(document: EditorDocument) {
        self.document = document
        style = document.beautify ?? BeautifyStyle()
        cancellable = document.$beautify.receive(on: DispatchQueue.main).sink { [weak self] in self?.style = $0 ?? BeautifyStyle() }
        if let data = UserDefaults.standard.data(forKey: Self.savedKey), let looks = try? JSONDecoder().decode([SavedLook].self, from: data) { savedLooks = looks }
    }

    var kind: BackgroundKind {
        if awaitingPicture { return .picture }
        switch style.background {
        case .gradient, .transparent: return .gradient
        case .solid: return .color
        case .wallpaper: return .wallpaper
        case .image: return .picture
        }
    }

    var activeLook: String? {
        BeautifyStyle.looks.first { $0.style == style }?.name ?? savedLooks.first { $0.style == style }?.name
    }

    /// Edits the style live; `commit()` ends the edit as one undo step.
    func edit(_ change: (inout BeautifyStyle) -> Void) {
        if dragStart == nil { dragStart = .some(document.beautify) }
        var new = document.beautify ?? BeautifyStyle(background: .transparent, padding: 0)
        change(&new)
        document.previewBeautify(new.isPlain ? nil : new)
        style = new
    }

    func commit() {
        guard let start = dragStart else { return }
        dragStart = nil
        document.commitBeautify(from: start)
    }

    func set(_ new: BeautifyStyle) { awaitingPicture = false; commit(); document.setBeautify(new.isPlain ? nil : new) }
    func apply(look: BeautifyStyle.Look) { set(look.style) }
    /// Whether the picture is dressed exactly as this use case would do it (so its row shows as chosen).
    func isActive(_ useCase: BeautifyUseCase) -> Bool {
        guard let current = document.beautify else { return false }
        return useCase.apply(current) == current
    }
    func apply(useCase: BeautifyUseCase) { set(useCase.apply(document.beautify ?? BeautifyStyle(background: .transparent, padding: 0))) }

    /// "2560 × 1440 px": the size of the picture Copy and Save will make.
    var outputDescription: String {
        let image = document.workingImage
        let probe = style.isPlain ? BeautifyStyle(background: .solid(.black), padding: 0) : style
        let size = style.isPlain ? image.pixelSize : BeautifyRenderer.outputSize(for: image.pixelSize, scale: image.scale, style: probe)
        return "\(Int(size.width)) × \(Int(size.height)) px"
    }
    func apply(saved: SavedLook) { set(saved.style) }

    func chooseKind(_ kind: BackgroundKind) {
        awaitingPicture = kind == .picture && !hasPicture
        switch kind {
        case .gradient: edit { if case .gradient = $0.background {} else { let g = BeautifyStyle.gradients[1]; $0.background = .gradient(from: g.from, to: g.to) } }
        case .color: edit { if case .solid = $0.background {} else { $0.background = .solid(BeautifyStyle.solids[0].color) } }
        case .wallpaper: edit { if case .wallpaper = $0.background {} else { let w = BeautifyStyle.wallpapers[0]; $0.background = .wallpaper(base: w.base, blobs: w.blobs) } }
        case .picture: break
        }
        if kind != .picture { commit() }
        ensureVisible()
    }

    /// A background only shows if there is room around the picture.
    func ensureVisible() { if style.padding < 8 { edit { $0.padding = 48 }; commit() } }

    var hasPicture: Bool { if case .image = style.background { true } else { false } }
    var pictureData: Data? { if case .image(let data) = style.background { data } else { nil } }
    func removePicture() { awaitingPicture = true; edit { $0.background = .gradient(from: BeautifyStyle.gradients[1].from, to: BeautifyStyle.gradients[1].to) }; commit() }

    /// Live edits from a colour well, which has no "finished" event: the undo step is closed shortly after the last change.
    func editSettling(_ change: @escaping (inout BeautifyStyle) -> Void) {
        edit(change)
        commitTask?.cancel()
        commitTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            if !Task.isCancelled { self?.commit() }
        }
    }

    func setPicture(_ data: Data) { awaitingPicture = false; edit { $0.background = .image(data) }; commit(); ensureVisible() }

    func saveCurrentLook() {
        let name = "My look \(savedLooks.count + 1)"
        savedLooks.append(SavedLook(name: name, style: style))
        if let data = try? JSONEncoder().encode(savedLooks) { UserDefaults.standard.set(data, forKey: Self.savedKey) }
    }

    func reset() { set(BeautifyStyle()) }
}

// MARK: - Stamps

/// The Stamp panel: which stamp the tool places, the emoji search, recents and the user's own pictures.
@MainActor
final class StampModel: ObservableObject {
    enum Tab: Int, CaseIterable { case symbols, emoji, mine
        var title: String { ["Symbols", "Emoji", "Mine"][rawValue] }
    }
    @Published var tab = Tab.symbols
    @Published var selected = StampContent.symbol("check")
    @Published private(set) var mine: [Data] = []
    @Published var query = ""
    @Published var category = EmojiCatalog.Category.marks
    @Published private(set) var recents = RecentStamps()
    @Published private(set) var tone = EmojiCatalog.SkinTone.none
    private(set) var quickCount = 12
    private(set) var maxEdge = 512
    var onPick: (() -> Void)?                          // a stamp was chosen: make the Stamp tool active

    static let recentKey = "editor.stamps.recent"
    static let recentCountKey = "editor.stamps.recentCount"
    static let quickCountKey = "editor.stamps.quickCount"
    static let toneKey = "editor.stamps.skinTone"
    static let maxEdgeKey = "editor.stamps.maxEdge"
    private static let legacyKey = "editor.stamps.mine"

    private let customStore: CustomStampStore
    private let settings: SettingsStore?

    init(store: CustomStampStore = .standard, settings: SettingsStore? = nil, defaults: UserDefaults = .standard) {
        customStore = store
        self.settings = settings
        // Pictures saved by an earlier version lived in the preferences. Move them to files once, then drop the old copy.
        if let legacy = defaults.array(forKey: Self.legacyKey) as? [Data], !legacy.isEmpty, store.migrate(legacy) {
            defaults.removeObject(forKey: Self.legacyKey)
        }
        mine = store.all()
        reloadSettings()
    }

    /// Reads the Settings values again (also when one changes while the editor is open).
    func reloadSettings() {
        guard let settings else { return }
        // A registry without these keys (a minimal one in a test) keeps the built-in defaults instead of failing.
        func known(_ id: String) -> Bool { settings.registry.definition(for: id) != nil }
        if known(Self.quickCountKey) { quickCount = min(max(settings.int(Self.quickCountKey), 0), 24) }
        if known(Self.maxEdgeKey) { maxEdge = min(max(settings.int(Self.maxEdgeKey), 64), 1024) }
        if known(Self.toneKey) { tone = EmojiCatalog.SkinTone(rawValue: settings.string(Self.toneKey)) ?? .none }
        if known(Self.recentKey) {
            recents = RecentStamps(json: settings.string(Self.recentKey), limit: known(Self.recentCountKey) ? settings.int(Self.recentCountKey) : 12)
        }
    }

    private func save(_ value: String, for id: String) {
        if let settings, settings.registry.definition(for: id) != nil { settings.set(value, for: id) }
    }

    // MARK: Emoji

    /// What the emoji grid shows: search results, or the chosen category.
    var visibleEmoji: [EmojiCatalog.Entry] {
        query.trimmingCharacters(in: .whitespaces).isEmpty ? EmojiCatalog.entries(in: category) : EmojiCatalog.search(query)
    }
    var isSearching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }
    var quickEmoji: [EmojiCatalog.Entry] { EmojiCatalog.quick(count: quickCount) }

    func display(_ entry: EmojiCatalog.Entry) -> String { EmojiCatalog.applying(tone, to: entry) }

    func setTone(_ newTone: EmojiCatalog.SkinTone) {
        tone = newTone
        save(newTone.rawValue, for: Self.toneKey)
    }

    func choose(_ content: StampContent) {
        selected = content
        recents.record(content)
        save(recents.json, for: Self.recentKey)
        onPick?()
    }

    func clearRecents() {
        recents.clear()
        save(recents.json, for: Self.recentKey)
    }

    // MARK: My pictures

    /// Adds the user's own pictures as stamps. Big pictures are scaled down first, so a stamp stays small in a saved file.
    func add(urls: [URL]) {
        var last: Data?
        for url in urls {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let png = pngStamp(from: source) else { continue }
            last = png
        }
        finishAdding(last)
    }

    /// Adds a picture from the clipboard (copied from a browser, Preview, Finder...). False when there is none.
    @discardableResult
    func addFromPasteboard(_ pasteboard: NSPasteboard = .general) -> Bool {
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingContentsConformToTypes: ["public.image"]]) as? [URL], !urls.isEmpty {
            add(urls: urls)
            return true
        }
        for type in [NSPasteboard.PasteboardType.png, .tiff] {
            if let data = pasteboard.data(forType: type), let source = CGImageSourceCreateWithData(data as CFData, nil), let png = pngStamp(from: source) {
                finishAdding(png)
                return true
            }
        }
        return false
    }

    /// Picture files dropped on the panel. True when something was taken.
    func addDropped(_ providers: [NSItemProvider]) -> Bool {
        let wanted = providers.filter { $0.canLoadObject(ofClass: URL.self) }
        guard !wanted.isEmpty else { return false }
        for provider in wanted {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                DispatchQueue.main.async { MainActor.assumeIsolated { self.add(urls: [url]) } }
            }
        }
        return true
    }

    private func pngStamp(from source: CGImageSource) -> Data? {
        guard let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: maxEdge,
            kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else { return nil }
        return NSBitmapImageRep(cgImage: thumb).representation(using: .png, properties: [:])
    }

    private func finishAdding(_ last: Data?) {
        guard let last else { return }
        guard customStore.add(last) else { return }
        mine = customStore.all()
        selected = .image(last)
        tab = .mine
        onPick?()
    }

    func remove(_ data: Data) {
        customStore.remove(data)
        mine = customStore.all()
        if selected == .image(data) { selected = .symbol("check") }
    }

    var customFolder: URL { customStore.directory }
}

// MARK: - Auto-redact

/// The Auto-redact panel: scan the picture, review what was found, then hide the checked items in one step.
@MainActor
final class AutoRedactModel: ObservableObject {
    enum Phase: Equatable { case idle, scanning, done }
    @Published private(set) var phase = Phase.idle
    @Published private(set) var findings: [PrivacyFinding] = []
    @Published var enabled: Set<PrivacyCategory> = Set(PrivacyCategory.allCases.filter(\.onByDefault))
    @Published private(set) var unchecked: Set<UUID> = []
    @Published private(set) var hidden: Set<UUID> = []
    @Published var mode = RedactionMode.solid
    @Published var strengthLevel = 1
    @Published var cover = RGBAColor(hex: "#14181CFF") ?? .black
    @Published var hovered: UUID?
    /// Called after items were hidden, with how many.
    var onHidden: ((Int) -> Void)?

    private let document: EditorDocument
    private var scannedPicture: ObjectIdentifier?
    private var scanID = UUID()
    /// Choosing the tool starts a scan. (Switched off by tests that only look at the panels.)
    var scansAutomatically = true
    var readingOptions: () -> TextReadingOptions = { TextReadingOptions() }
    /// The canvas must redraw its overlay.
    var changed: (() -> Void)?

    init(document: EditorDocument) { self.document = document }

    /// Findings of the categories switched on, that are not hidden yet.
    var visible: [PrivacyFinding] { findings.filter { enabled.contains($0.category) && !hidden.contains($0.id) } }
    var checked: [PrivacyFinding] { visible.filter { !unchecked.contains($0.id) } }
    func count(_ category: PrivacyCategory) -> Int { findings.filter { $0.category == category && !hidden.contains($0.id) }.count }
    func isChecked(_ finding: PrivacyFinding) -> Bool { !unchecked.contains(finding.id) }

    /// Reads the picture, unless it has been read already. Runs off the main thread: nothing is uploaded.
    func scanIfNeeded(force: Bool = false) {
        guard force || scansAutomatically || phase != .idle else { return }
        let picture = document.workingImage.cgImage
        let id = ObjectIdentifier(picture)
        guard force || scannedPicture != id else { return }
        scannedPicture = id
        phase = .scanning
        findings = []; unchecked = []; hidden = []
        let token = UUID()
        scanID = token
        let options = readingOptions()
        Task { [weak self] in
            let found = await runBlocking { PrivacyScanner.scan(picture, options: options) }
            guard let self, self.scanID == token else { return }            // the picture changed meanwhile
            self.findings = found
            self.phase = .done
            self.changed?()
        }
    }

    func toggle(_ finding: PrivacyFinding) {
        if unchecked.contains(finding.id) { unchecked.remove(finding.id) } else { unchecked.insert(finding.id) }
        changed?()
    }

    func toggleCategory(_ category: PrivacyCategory) {
        if enabled.contains(category) { enabled.remove(category) } else { enabled.insert(category) }
        changed?()
    }

    /// Covers what is checked, as one undoable step.
    @discardableResult
    func hideChecked() -> Int {
        let items = checked
        guard !items.isEmpty else { return 0 }
        let covers = RedactionPlan.annotations(for: items, mode: mode, strengthLevel: strengthLevel, cover: cover)
        document.clearAnnotationSelection()
        guard document.addAnnotations(covers, name: "Auto-redact") else { return 0 }
        hidden.formUnion(items.map(\.id))
        changed?()
        onHidden?(items.count)
        return items.count
    }

    /// Hiding something and then undoing it brings its box back.
    func syncAfterHistoryChange() {
        // Findings are tied to a picture, not to the covers: undo brings the covers' boxes back by clearing `hidden` when no covers remain.
        if !document.annotations.contains(where: { $0.shape is RedactBrushShape }) && !hidden.isEmpty { hidden = []; changed?() }
    }

    func finding(at point: CGPoint, slop: CGFloat) -> PrivacyFinding? {
        visible.filter { $0.rects.contains { $0.insetBy(dx: -slop, dy: -slop).contains(point) } }
            .min { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }
    }

    static func colour(for category: PrivacyCategory) -> NSColor {
        switch category {
        case .email: NSColor(srgbRed: 0.114, green: 0.529, blue: 0.663, alpha: 1)
        case .phone: NSColor(srgbRed: 0.482, green: 0.380, blue: 1, alpha: 1)
        case .card: NSColor(srgbRed: 0.898, green: 0.220, blue: 0.231, alpha: 1)
        case .key: NSColor(srgbRed: 1, green: 0.690, blue: 0.125, alpha: 1)
        case .face: NSColor(srgbRed: 0.184, green: 0.749, blue: 0.443, alpha: 1)
        case .name: NSColor(srgbRed: 0.839, green: 0.200, blue: 0.424, alpha: 1)
        case .password: NSColor(srgbRed: 0.945, green: 0.357, blue: 0.188, alpha: 1)
        case .username: NSColor(srgbRed: 0.231, green: 0.510, blue: 0.965, alpha: 1)
        case .network: NSColor(srgbRed: 0.075, green: 0.647, blue: 0.608, alpha: 1)
        case .identity: NSColor(srgbRed: 0.659, green: 0.333, blue: 0.969, alpha: 1)
        case .address: NSColor(srgbRed: 0.545, green: 0.451, blue: 0.333, alpha: 1)
        }
    }
}

// MARK: - Remove background

/// The Remove Background panel. It works as a session, the way cut-out tools in photo editors do: detect the subject, see the result
/// over a checkerboard, touch it up with a Keep / Erase brush, soften the edge, choose what goes behind it, then Apply (one undo step)
/// or Cancel. Nothing changes in the picture until Apply.
@MainActor
final class RemoveBackgroundModel: ObservableObject {
    enum Phase: Equatable { case idle, working, editing, failed(String) }
    enum Fill: Int, CaseIterable { case transparent, color
        var title: String { ["Transparent", "Color"][rawValue] }
    }
    @Published private(set) var phase = Phase.idle
    @Published var fill = Fill.transparent { didSet { live = nil; prepareLive(); refreshPreview() } }
    @Published var fillColor = RGBAColor.white { didSet { live = nil; prepareLive(); refreshPreview() } }
    /// Brush: adds to the subject (Keep) or takes away from it (Erase).
    @Published var keepBrush = true
    @Published var brushSize = 40
    /// Soft edge, in pixels.
    @Published var feather = 1 { didSet { refreshPreview() } }
    /// Moves the edge in (negative) or out (positive), in pixels: pulls in a halo of old background.
    @Published var edgeShift = 0 { didSet { refreshPreview() } }
    /// Shows the untouched photo, to compare.
    @Published var showOriginal = false { didSet { onPreviewChanged?() } }
    @Published private(set) var preview: CGImage?
    /// The Pick Color tool is borrowed for a moment to choose the color behind the subject; the cut-out session stays open meanwhile.
    @Published private(set) var isPicking = false
    var onRequestPick: (() -> Void)?

    private let document: EditorDocument
    private var mask: CutoutMask?
    private var photo: CGImage?
    private var token = UUID()
    // Fast path while brushing: a picture patched in place under the brush (see `LivePreview`).
    private var live: LivePreview?
    private var liveBuilding = false
    private var maskVersion = 0
    private var strokeDirty = false
    private var rendering = false
    private var renderAgain = false
    /// The canvas must show `shownImage` (the preview or the photo).
    var onPreviewChanged: (() -> Void)?
    var onDone: ((String) -> Void)?

    init(document: EditorDocument) { self.document = document }

    var isAvailable: Bool { BackgroundRemoval.isAvailable }
    var isEditing: Bool { phase == .editing }
    /// What the canvas shows while editing, or nil when the normal picture should show.
    var shownImage: CGImage? { phase == .editing && !showOriginal ? preview : nil }

    /// Finds the main subject.
    func detect() {
        guard phase != .working else { return }
        phase = .working
        let picture = document.workingImage.cgImage
        photo = picture
        Task { [weak self] in
            let result = await runBlocking { Result { try BackgroundRemoval.subjectMask(of: picture) } }
            guard let self, self.phase == .working else { return }          // cancelled meanwhile
            switch result {
            case .success(let data):
                guard let mask = CutoutMask(png: data, width: picture.width, height: picture.height) else { self.phase = .failed("Could not read the result."); return }
                self.startSession(mask: mask, photo: picture)
            case .failure(let error):
                switch error as? BackgroundRemovalError {
                case .unsupported: self.phase = .failed("Removing a background needs macOS 14 or later.")
                case .noSubject: self.phase = .failed("No clear subject found. Crowds, busy scenes and screenshots are hard to read automatically.")
                default: self.phase = .failed("Could not remove the background. Try again.")
                }
            }
        }
    }

    /// For pictures the detector cannot read (a dense crowd, a screenshot): start from nothing, or from the Area / Lasso selection, and
    /// paint the subject in with the Keep brush.
    var hasUsableSelection: Bool {
        guard let area = document.selection else { return false }
        return area.bounds.integral != document.imageBounds
    }

    func startManually() {
        let picture = document.workingImage.cgImage
        let selection = hasUsableSelection ? document.selection : nil
        guard let mask = CutoutMask(width: picture.width, height: picture.height, keeping: selection) else { phase = .failed("Could not start."); return }
        keepBrush = true
        startSession(mask: mask, photo: picture)
        if selection != nil { document.clearSelection() }
    }

    /// Begins touching up a mask (the detected subject; tests give their own).
    func startSession(mask: CutoutMask, photo: CGImage) {
        self.mask = mask
        self.photo = photo
        showOriginal = false
        edgeShift = 0
        live = nil
        phase = .editing
        prepareLive()
        refreshPreview()
    }

    /// A brush stroke on the picture (picture pixels). `invert` swaps Keep and Erase for this stroke (Option held).
    func paint(from: CGPoint, to: CGPoint, invert: Bool) {
        guard phase == .editing, let mask else { return }
        mask.paint(from: from, to: to, diameter: CGFloat(brushSize), keep: keepBrush != invert)
        maskVersion += 1
        if showOriginal { showOriginal = false }
        if let live, let snapshot = mask.snapshot() {
            let reach = CGFloat(brushSize) / 2 + 3
            let area = CGRect(x: min(from.x, to.x) - reach, y: min(from.y, to.y) - reach,
                              width: abs(from.x - to.x) + reach * 2, height: abs(from.y - to.y) + reach * 2)
            if let image = live.update(mask: snapshot, dirty: area) {
                preview = image
                strokeDirty = true
                onPreviewChanged?()
            }
        } else {
            refreshPreview()
        }
    }

    /// The brush was lifted: draw the properly softened and shifted edge once.
    func endStroke() {
        guard strokeDirty else { return }
        strokeDirty = false
        refreshPreview()
    }

    func startOver() { mask?.reset(); maskVersion += 1; live = nil; prepareLive(); refreshPreview() }

    /// Builds the patchable picture away from the main thread; strokes use it once it is ready (until then they redraw in full).
    private func prepareLive() {
        guard phase == .editing, !liveBuilding, let mask, let photo, let snapshot = mask.snapshot() else { return }
        liveBuilding = true
        let (version, color) = (maskVersion, fill == .color ? fillColor : RGBAColor.clear)
        Task { [weak self] in
            let built = await runBlocking { LivePreview(photo: photo, mask: snapshot, fill: color) }
            guard let self else { return }
            self.liveBuilding = false
            guard self.phase == .editing else { return }
            let currentColor = self.fill == .color ? self.fillColor : RGBAColor.clear
            if self.maskVersion == version, currentColor == color { self.live = built } else { self.prepareLive() }
        }
    }

    /// Lets the user click any pixel of the picture to use its color behind the subject.
    func beginPick() {
        guard phase == .editing else { return }
        isPicking = true
        onRequestPick?()
    }

    /// Uses a color picked from the picture as the backdrop; returns true when the pick belonged to this session.
    func takePicked(_ color: RGBAColor) -> Bool {
        guard isPicking, phase == .editing else { return false }
        isPicking = false
        fillColor = RGBAColor(red: color.red, green: color.green, blue: color.blue, alpha: 1)
        fill = .color
        return true
    }

    /// The Pick tool was chosen from the ribbon during a cut-out: same detour, without asking the tool to open itself.
    func beginPickQuietly() { isPicking = true }

    /// Leaves the picking detour without a color.
    func endPick() { isPicking = false }

    func cancel() {
        isPicking = false
        live = nil
        strokeDirty = false
        token = UUID()
        mask = nil; photo = nil; preview = nil
        showOriginal = false
        phase = .idle
        onPreviewChanged?()
    }

    /// Makes the cut real: one undoable step on the picture.
    func apply() {
        guard phase == .editing, let mask, let data = mask.pngData(feather: feather, shift: edgeShift) else { return }
        let color = fill == .color ? fillColor : RGBAColor.clear
        cancel()
        document.apply(.maskBackground(mask: data, fill: color))
        onDone?("Background removed")
    }

    private func refreshPreview() {
        guard phase == .editing, let mask, let photo, let raw = mask.snapshot() else { return }
        // One render at a time; if things changed meanwhile, one more follows. Never a queue of stale renders.
        if rendering { renderAgain = true; return }
        rendering = true
        let (fill, color, soft, shift) = (self.fill, fillColor, feather, edgeShift)
        let (id, version) = (token, maskVersion)
        Task { [weak self] in
            let image = await runBlocking { CutoutMask.render(photo: photo, mask: raw, fill: fill == .color ? color : .clear, feather: soft, shift: shift) }
            guard let self else { return }
            self.rendering = false
            if self.token == id, self.phase == .editing, self.maskVersion == version {
                self.preview = image
                self.onPreviewChanged?()
            }
            if self.renderAgain { self.renderAgain = false; self.refreshPreview() }
        }
    }
}

/// Runs slow drawing work off the main thread while a slider is dragged: only the newest request matters, so while one render runs
/// the next one waits and older waiting ones are dropped. The picture then always catches up with the slider, and never queues up.
@MainActor
final class LatestRenderer {
    private var busy = false
    private var pending: (@Sendable () -> CGImage?)?
    var onResult: ((CGImage?) -> Void)?
    /// How a render is run: off the main thread by default. (Tests run it in place.)
    private let runner: (@escaping @Sendable () -> CGImage?) async -> CGImage?

    init(runner: @escaping (@escaping @Sendable () -> CGImage?) async -> CGImage? = { await runBlocking($0) }) { self.runner = runner }

    func submit(_ work: @escaping @Sendable () -> CGImage?) {
        if busy { pending = work; return }
        run(work)
    }

    func cancel() { pending = nil }

    private func run(_ work: @escaping @Sendable () -> CGImage?) {
        busy = true
        Task { [weak self] in
            guard let self else { return }
            let image = await self.runner(work)
            self.busy = false
            if let next = self.pending { self.pending = nil; self.run(next); if image != nil { self.onResult?(image) }; return }
            self.onResult?(image)
        }
    }
}
