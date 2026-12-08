import AppKit
import CoreModels
import History

/// What the menu bar panel shows and what it can do. Filled each time the panel opens; the actions are given by the status item.
@MainActor
final class MenuPanelModel: ObservableObject {
    struct Capture: Identifiable, Equatable {
        let id: String
        let title: String
        let shortcut: KeyShortcut?
    }
    struct Video: Identifiable, Equatable {
        let url: URL
        let date: Date
        var id: URL { url }
    }
    struct Recording: Equatable {
        enum Phase: Equatable { case idle, starting, recording, paused, finishing }
        var phase = Phase.idle
        var elapsed = 0.0
        /// "Region  1280 × 720", once known.
        var summary: String?
        var hasLastRegion = false
    }
    enum RecentKind { case images, videos }

    enum Action: Equatable {
        case capture(String)
        case record(String)                 // "display", "region", "window"
        case recordLast, stop, pauseResume, restart, cancelRecording
        case editor, studio, history, clipboard, pinClipboard, open
        case openImage(UUID), openVideo(URL), clearVideos
        case togglePanel, toggleSound, appearance(String), settings, quit
    }

    /// The order of the capture tiles, as designed. The first is the primary one.
    static let tileOrder = ["region", "fullScreen", "activeWindow", "windowObject", "scrollingWindow", "freehand", "fixedSize", "allDisplays"]
    /// The two wider buttons under the tiles.
    static let pillOrder = ["repeatLast", "captureText"]
    /// Short names that fit a tile. A mode not listed keeps its own title.
    static let shortTitles = ["region": "Region", "fullScreen": "Full screen", "activeWindow": "Front window", "windowObject": "Smart pick",
                              "scrollingWindow": "Scrolling", "freehand": "Freehand", "fixedSize": "Fixed size", "allDisplays": "All displays",
                              "repeatLast": "Repeat last", "captureText": "Grab text"]

    @Published var captures: [Capture] = []
    @Published var recording = Recording()
    @Published var recordShortcut: KeyShortcut?
    @Published var studioShortcut: KeyShortcut?
    @Published var historyShortcut: KeyShortcut?
    @Published var panelShortcut: KeyShortcut?
    /// The source the record shortcut starts with.
    @Published var preferredSource = "display"
    @Published var historyEnabled = true
    @Published var images: [HistoryEntry] = []
    @Published var videos: [Video] = []
    @Published var recentKind = RecentKind.images
    @Published var panelVisible = false
    @Published var soundOn = true
    @Published var appearance = "system"
    @Published var hasOpenEditors = false

    var thumbnailURL: (UUID) -> URL? = { _ in nil }
    /// Does what a button asks for.
    var perform: (Action) -> Void = { _ in }

    var tiles: [Capture] {
        let known = Self.tileOrder.compactMap { id in captures.first { $0.id == id } }
        // A mode added later still gets a tile.
        let others = captures.filter { !Self.tileOrder.contains($0.id) && !Self.pillOrder.contains($0.id) }
        return known + others
    }
    var pills: [Capture] { Self.pillOrder.compactMap { id in captures.first { $0.id == id } } }

    func shortTitle(_ capture: Capture) -> String { Self.shortTitles[capture.id] ?? capture.title }

    /// When every capture shortcut uses the same modifiers, they are written once above the tiles and each keycap shows only its key.
    var sharedModifiers: KeyShortcut.Modifiers? {
        let used = captures.compactMap(\.shortcut?.modifiers)
        guard let first = used.first, !first.isEmpty, used.allSatisfy({ $0 == first }) else { return nil }
        return first
    }

    func keycap(_ shortcut: KeyShortcut?) -> String? {
        guard let shortcut else { return nil }
        return shortcut.modifiers == sharedModifiers ? shortcut.keyLabel : shortcut.displayString
    }

    var modifierSymbols: String {
        guard let modifiers = sharedModifiers else { return "" }
        return KeyShortcut(keyCode: 0, modifiers: modifiers, keyLabel: "").displayString
    }

    /// A bare key pressed while the panel is open does what the keycap with that key does.
    func action(forKey key: String) -> Action? {
        let key = key.lowercased()
        func matches(_ shortcut: KeyShortcut?) -> Bool { shortcut.map { $0.keyLabel.lowercased() == key } ?? false }
        if recording.phase == .recording || recording.phase == .paused {
            if matches(recordShortcut) { return .stop }
            if let found = captures.first(where: { ["region", "activeWindow", "fullScreen"].contains($0.id) && matches($0.shortcut) }) { return .capture(found.id) }
        } else if recording.phase == .idle {
            if let found = captures.first(where: { matches($0.shortcut) }) { return .capture(found.id) }
            if matches(recordShortcut) { return .record(preferredSource) }
        }
        if matches(studioShortcut) { return .studio }
        if matches(historyShortcut) { return .history }
        if matches(panelShortcut) { return .togglePanel }
        return nil
    }
}
