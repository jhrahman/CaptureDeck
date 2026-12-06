import AppKit
import Cloud
import CoreModels
import EditorEngine
import EditorUI
import History
import Platform
import Settings

/// What the History settings say, read each time it is needed so a change applies to the very next capture.
struct HistoryOptions {
    var enabled: Bool
    var keepEditable: Bool
    var flattenRedactions: Bool
    var indexText: Bool
    var limits: HistoryLimits
    var menuItems: Int

    @MainActor init(store: SettingsStore) {
        enabled = store.bool(SettingID.historyEnabled)
        keepEditable = store.bool(SettingID.historyKeepEditable)
        flattenRedactions = store.bool(SettingID.historyFlatten)
        indexText = store.bool(SettingID.historyIndexText)
        limits = HistoryLimits(maxItems: store.int(SettingID.historyMaxItems), maxAgeDays: store.int(SettingID.historyMaxAge),
                               maxMegabytes: store.int(SettingID.historyMaxMB))
        menuItems = min(max(store.int(SettingID.historyMenuItems), 0), 20)
    }
}

/// Saves every capture to the history (off the main thread), keeps edits made in the editor, and opens entries again.
@MainActor
final class HistoryController: ObservableObject {
    let store: HistoryStore
    private let settings: SettingsStore
    private weak var editor: EditorStore?
    /// Set by the app, so entries can be uploaded.
    var cloud: CloudUploadService?
    var canUpload: Bool { cloud?.isEnabled == true }
    /// Goes up whenever the list changed, so an open history window reloads.
    @Published private(set) var revision = 0
    /// The newest entries, for the menu bar menu (which has to be built at once, not after a disk read).
    private(set) var recent: [HistoryEntry] = []

    init(settings: SettingsStore, editor: EditorStore, store: HistoryStore = HistoryStore(directory: HistoryStore.standardDirectory)) {
        self.settings = settings
        self.editor = editor
        self.store = store
    }

    var options: HistoryOptions { HistoryOptions(store: settings) }

    /// At launch: apply the limits (a limit may have been lowered) and prepare the menu's list. Quiet, low priority.
    func start() {
        Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            let options = await self.options
            if options.limits != HistoryLimits(maxItems: 0, maxAgeDays: 0, maxMegabytes: 0) { await self.store.prune(options.limits) }
            await self.refreshRecent()
        }
    }

    // MARK: Saving

    /// A new capture. Returns the id it will have in the history (so the editor can save edits back to it), or nil when history is off.
    func record(_ image: CapturedImage) -> UUID? {
        let options = self.options
        guard options.enabled else { return nil }
        let id = UUID()
        let title = Self.title(for: Date())
        let store = store
        Task.detached(priority: .utility) { [weak self] in
            guard let png = HistoryImages.pngData(image.cgImage), let thumb = HistoryImages.thumbnailJPEG(image.cgImage) else { return }
            do {
                try await store.add(id: id, title: title, width: image.cgImage.width, height: image.cgImage.height, png: png, thumbnail: thumb,
                                    scale: Double(image.scale))
                await store.prune(options.limits)
            } catch { return }
            await self?.changed()
            if options.indexText {
                let text = TextLayout.text(from: TextDetector.words(in: image.cgImage))
                if !text.isEmpty { await store.setText(text, for: id) }
            }
        }
        return id
    }

    /// An editor is closing: keep what was done in it with the capture.
    func documentWillClose(_ document: EditorDocument) {
        let options = self.options
        guard options.enabled, options.keepEditable, let id = document.historyID, document.hasEdits else { return }
        let flatten = document.containsRedactions && options.flattenRedactions
        let exported = document.exportImage()                                  // rendering has to happen here, the rest does not
        let snapshot = flatten ? nil : try? document.projectSnapshot()
        let store = store
        Task.detached(priority: .utility) { [weak self] in
            guard let thumb = HistoryImages.thumbnailJPEG(exported.cgImage) else { return }
            let width = exported.cgImage.width, height = exported.cgImage.height
            if flatten {
                guard let png = HistoryImages.pngData(exported.cgImage) else { return }
                try? await store.update(id, png: png, thumbnail: thumb, project: nil, width: width, height: height)
            } else if let snapshot, let original = try? Data(contentsOf: store.imageURL(id)), let deck = try? snapshot.encoded(originalPNG: original) {
                try? await store.update(id, png: nil, thumbnail: thumb, project: deck, width: width, height: height)
            }
            await self?.changed()
        }
    }

    private func changed() {
        revision += 1
        Task { await refreshRecent() }
    }

    func refreshRecent() async {
        let count = options.menuItems
        recent = count > 0 ? Array(await store.entries().prefix(count)) : []
    }

    static func title(for date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return "Screenshot " + f.string(from: date)
    }

    // MARK: Using entries

    /// Opens an entry in the editor, with its edits when it has them.
    func open(_ entry: HistoryEntry) {
        let store = store
        Task {
            if entry.hasProject, let document = try? EditorDocument.openProject(at: store.projectURL(entry.id)) {
                document.projectURL = nil
                document.title = entry.title
                document.historyID = entry.id
                editor?.open(document: document)
                return
            }
            guard let image = await Self.loadImage(at: store.imageURL(entry.id), scale: entry.scale) else { return }
            editor?.open(image: image.withHistoryID(entry.id), title: entry.title)
        }
    }

    private static func loadImage(at url: URL, scale: Double) async -> CapturedImage? {
        await Task.detached(priority: .userInitiated) { () -> CapturedImage? in
            guard let data = try? Data(contentsOf: url), let cg = HistoryImages.decode(data) else { return nil }
            return CapturedImage(cgImage: cg, scale: CGFloat(scale))
        }.value
    }

    /// The picture as the user finished it (with their edits applied), for copying, saving or dragging out.
    func finishedImage(_ entry: HistoryEntry) async -> CapturedImage? {
        if entry.hasProject, let document = try? EditorDocument.openProject(at: store.projectURL(entry.id)) { return document.exportImage() }
        return await Self.loadImage(at: store.imageURL(entry.id), scale: entry.scale)
    }

    func copy(_ entry: HistoryEntry) {
        Task { if let image = await finishedImage(entry) { try? ClipboardManager().copy(image) } }
    }

    func saveAs(_ entry: HistoryEntry) {
        Task {
            guard let image = await finishedImage(entry), let data = await Task.detached(operation: { HistoryImages.pngData(image.cgImage) }).value else { return }
            let panel = NSSavePanel()
            panel.nameFieldStringValue = entry.title + ".png"
            panel.allowedContentTypes = [.png]
            guard panel.runModal() == .OK, let url = panel.url else { return }
            try? data.write(to: url, options: .atomic)
        }
    }

    func upload(_ entries: [HistoryEntry]) {
        for entry in entries {
            Task {
                guard let image = await finishedImage(entry) else { return }
                cloud?.upload(image, context: NamingContext(kind: "screenshot"))
            }
        }
    }

    /// Floats the finished picture above every window.
    func pin(_ entry: HistoryEntry) {
        Task { if let image = await finishedImage(entry) { PinBoard.pin(image) } }
    }

    /// Reads the words in the picture and puts them on the clipboard. Reading takes a moment, so it runs off the main thread.
    func copyText(_ entry: HistoryEntry, done: @escaping @MainActor (Bool) -> Void = { _ in }) {
        Task {
            guard let image = await finishedImage(entry) else { done(false); return }
            let text = await Task.detached { TextLayout.text(from: TextDetector.words(in: image.cgImage)) }.value
            let found = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if found { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) }
            done(found)
        }
    }

    /// The saved files themselves, ready to paste into a chat, an email or a folder.
    func copyFiles(_ entries: [HistoryEntry]) {
        let urls = entries.compactMap { dragFile(for: $0) }
        guard !urls.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(urls.map { $0 as NSURL })
    }

    func copyPath(_ entry: HistoryEntry) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(store.imageURL(entry.id).path, forType: .string)
    }

    func openWithDefaultApp(_ entry: HistoryEntry) { NSWorkspace.shared.open(store.imageURL(entry.id)) }

    /// A second copy of the capture in the history, to edit without touching the first.
    func duplicate(_ entry: HistoryEntry) {
        Task {
            guard let image = await finishedImage(entry) else { return }
            _ = record(image)
        }
    }

    func reveal(_ entry: HistoryEntry) { NSWorkspace.shared.activateFileViewerSelecting([store.imageURL(entry.id)]) }

    func delete(_ entries: [HistoryEntry]) {
        Task { for entry in entries { await store.delete(entry.id) }; changed() }
    }

    func clearAll() {
        Task { await store.clear(); changed() }
    }

    func openFolder() {
        try? FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        NSWorkspace.shared.open(store.directory)
    }

    /// A file to drag out into another app: the saved picture, or for an edited capture a rendered copy of the finished result.
    func dragFile(for entry: HistoryEntry) -> URL? {
        guard entry.hasProject else { return store.imageURL(entry.id) }
        guard let image = (try? EditorDocument.openProject(at: store.projectURL(entry.id)))?.exportImage(),
              let data = HistoryImages.pngData(image.cgImage) else { return nil }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("capturedeck-history-drag", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(entry.title + ".png")
        return (try? data.write(to: url, options: .atomic)) != nil ? url : nil
    }
}
