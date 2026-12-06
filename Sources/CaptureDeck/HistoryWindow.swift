import AppKit
import DesignSystem
import History
import Platform
import SwiftUI

/// What the history window shows: the entries matching the search, and the thumbnails (loaded only when they scroll into view).
@MainActor
final class HistoryModel: ObservableObject {
    @Published private(set) var entries: [HistoryEntry] = []
    @Published var query = "" { didSet { scheduleReload() } }
    @Published var selection: Set<UUID> = []
    @Published private(set) var totalCount = 0
    @Published private(set) var totalBytes = 0
    @Published private(set) var loaded = false

    let controller: HistoryController
    private var reloadTask: Task<Void, Never>?

    init(controller: HistoryController) { self.controller = controller }

    func scheduleReload(immediately: Bool = false) {
        reloadTask?.cancel()
        reloadTask = Task { [weak self] in
            if !immediately { try? await Task.sleep(nanoseconds: 150_000_000) }       // wait for a pause in typing
            guard !Task.isCancelled, let self else { return }
            let store = self.controller.store
            let found = await store.search(self.query)
            let count = await store.count(), bytes = await store.totalBytes()
            guard !Task.isCancelled else { return }
            self.entries = found
            self.totalCount = count
            self.totalBytes = bytes
            self.selection = self.selection.filter { id in found.contains { $0.id == id } }
            self.loaded = true
        }
    }

    var selectedEntries: [HistoryEntry] { entries.filter { selection.contains($0.id) } }
}

/// A few hundred small pictures at most are kept in memory at a time.
@MainActor
final class ThumbnailCache {
    static let shared = ThumbnailCache()
    private let cache: NSCache<NSUUID, NSImage> = { let c = NSCache<NSUUID, NSImage>(); c.countLimit = 150; return c }()

    func image(for id: UUID) -> NSImage? { cache.object(forKey: id as NSUUID) }
    func store(_ image: NSImage, for id: UUID) { cache.setObject(image, forKey: id as NSUUID) }
    func forget(_ id: UUID) { cache.removeObject(forKey: id as NSUUID) }
    func removeAll() { cache.removeAllObjects() }
}

private struct HistoryThumbnail: View {
    let entry: HistoryEntry
    let url: URL
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: .quaternaryLabelColor).opacity(0.25))
            if let image { Image(nsImage: image).resizable().scaledToFit().padding(4) }
            else { ProgressView().controlSize(.small) }
        }
        .frame(height: 124)
        .task(id: entry.id.uuidString + String(entry.bytes)) {
            if let cached = ThumbnailCache.shared.image(for: entry.id), entry.bytes == cachedBytes[entry.id] { image = cached; return }
            let loaded = await Task.detached(priority: .userInitiated) { () -> NSImage? in
                guard let data = try? Data(contentsOf: url) else { return nil }
                return NSImage(data: data)
            }.value
            if let loaded { ThumbnailCache.shared.store(loaded, for: entry.id); cachedBytes[entry.id] = entry.bytes; image = loaded }
        }
        .accessibilityHidden(true)
    }
}
/// Which version of an entry's thumbnail is cached (an entry changes when it is edited).
@MainActor private var cachedBytes: [UUID: Int] = [:]

struct HistoryView: View {
    @ObservedObject var model: HistoryModel
    @ObservedObject var controller: HistoryController
    @State private var confirmClear = false

    private let columns = [GridItem(.adaptive(minimum: 190, maximum: 260), spacing: 14)]

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            if model.entries.isEmpty { empty } else { grid }
        }
        .frame(minWidth: 520, minHeight: 360)
        .onAppear { model.scheduleReload(immediately: true) }
        .onChange(of: controller.revision) { _ in model.scheduleReload(immediately: true) }
        .confirmationDialog("Clear the whole capture history?", isPresented: $confirmClear) {
            Button("Clear \(model.totalCount) captures", role: .destructive) { controller.clearAll(); ThumbnailCache.shared.removeAll() }
        } message: { Text("The saved pictures and edits are deleted from this Mac. This cannot be undone.") }
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Search by name or by text in the picture", text: $model.query).textFieldStyle(.plain)
                .accessibilityLabel("Search captures")
            Spacer(minLength: 8)
            Text(summary).font(.caption).foregroundStyle(.secondary)
            Button { controller.openFolder() } label: { Image(systemName: "folder") }.help("Show the history folder").accessibilityLabel("Show the history folder")
            Button { confirmClear = true } label: { Image(systemName: "trash") }.help("Clear all history…").accessibilityLabel("Clear all history")
                .disabled(model.totalCount == 0)
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 14).frame(height: 44)
    }

    private var summary: String {
        let size = ByteCountFormatter.string(fromByteCount: Int64(model.totalBytes), countStyle: .file)
        return model.query.isEmpty ? "\(model.totalCount) captures · \(size)" : "\(model.entries.count) of \(model.totalCount)"
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 16) {
                ForEach(model.entries) { entry in cell(entry) }
            }
            .padding(16)
        }
    }

    private func cell(_ entry: HistoryEntry) -> some View {
        let selected = model.selection.contains(entry.id)
        return VStack(alignment: .leading, spacing: 6) {
            HistoryThumbnail(entry: entry, url: controller.store.thumbnailURL(entry.id))
            Text(entry.title).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
            HStack(spacing: 4) {
                Text(entry.date, style: .relative).monospacedDigit()
                Text("· \(entry.width)×\(entry.height)")
                if entry.hasProject { Image(systemName: "pencil.tip.crop.circle").help("Has edits you can change") }
            }
            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(selected ? Color.accentColor.opacity(0.18) : .clear))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { controller.open(entry) }
        .onTapGesture { select(entry) }
        .onDrag { dragProvider(for: entry) }
        .contextMenu { menu(for: entry) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(entry.title), \(entry.width) by \(entry.height) pixels\(entry.hasProject ? ", has edits" : "")")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(named: "Open in editor") { controller.open(entry) }
        .accessibilityAction(named: "Delete") { controller.delete([entry]) }
    }

    private func select(_ entry: HistoryEntry) {
        if NSEvent.modifierFlags.contains(.command) {
            if model.selection.contains(entry.id) { model.selection.remove(entry.id) } else { model.selection.insert(entry.id) }
        } else { model.selection = [entry.id] }
    }

    private func dragProvider(for entry: HistoryEntry) -> NSItemProvider {
        guard let url = controller.dragFile(for: entry), let provider = NSItemProvider(contentsOf: url) else { return NSItemProvider() }
        return provider
    }

    @ViewBuilder private func menu(for entry: HistoryEntry) -> some View {
        let targets = model.selection.contains(entry.id) ? model.selectedEntries : [entry]
        Button("Open in Editor") { controller.open(entry) }
        Button("Copy Image") { controller.copy(entry) }
        Button(targets.count > 1 ? "Copy \(targets.count) Files" : "Copy File") { controller.copyFiles(targets) }
        Button("Copy Text from Picture") { controller.copyText(entry) }
        Button("Pin to Screen") { controller.pin(entry) }
        Divider()
        Button("Save As…") { controller.saveAs(entry) }
        Button("Duplicate") { controller.duplicate(entry) }
        Button("Open with Default App") { controller.openWithDefaultApp(entry) }
        Button("Show in Finder") { controller.reveal(entry) }
        Button("Copy File Path") { controller.copyPath(entry) }
        if controller.canUpload { Button(targets.count > 1 ? "Upload \(targets.count) Captures" : "Upload") { controller.upload(targets) } }
        Divider()
        Button(targets.count > 1 ? "Delete \(targets.count) Captures" : "Delete", role: .destructive) { controller.delete(targets) }
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Image(systemName: model.query.isEmpty ? "clock.arrow.circlepath" : "magnifyingglass").font(.system(size: 34)).foregroundStyle(.secondary)
            Text(model.query.isEmpty ? (model.loaded ? "No captures yet" : "Loading…") : "Nothing matches “\(model.query)”").font(.headline)
            if model.query.isEmpty && model.loaded {
                Text("Screenshots you take appear here. Turn history on or off in Settings → History.").font(.subheadline)
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
        .padding(40).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The window. It builds its contents when shown and drops them when closed, so a closed history costs no memory.
@MainActor
final class HistoryWindowController: NSObject, NSWindowDelegate {
    private let controller: HistoryController
    private var window: NSWindow?

    init(controller: HistoryController) { self.controller = controller }

    var isVisible: Bool { window?.isVisible == true }

    func show() {
        if let window { window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); return }
        let model = HistoryModel(controller: controller)
        let host = NSHostingView(rootView: HistoryView(model: model, controller: controller))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 920, height: 620), styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "Capture History"
        window.contentView = host
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.setFrameAutosaveName("CaptureDeckHistory")
        window.center()
        self.window = window
        ActivationPolicyManager.shared.retain(self)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        window?.contentView = nil
        window = nil
        ThumbnailCache.shared.removeAll()
        ActivationPolicyManager.shared.release(self)
    }
}
