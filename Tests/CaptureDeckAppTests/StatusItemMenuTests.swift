import AppKit
import CaptureEngine
import CoreModels
import EditorUI
import History
import Settings
import Testing
@testable import CaptureDeck

@MainActor
@Suite(.serialized)
struct StatusItemMenuTests {
    /// The menu is built again whenever a shortcut, the theme or the recording changes. Once, building it again failed (a submenu that
    /// already belonged to the old menu was handed to the new one), AppKit swallowed the error, and the menu stopped following the app.
    @Test func theMenuCanBeBuiltAgainAndAgainAndKeepsItsEntries() {
        _ = NSApplication.shared
        let suite = "StatusItemMenuTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(registry: AppSettings.registry(modes: []), defaults: defaults)
        let editor = EditorStore(settings: settings)
        let history = HistoryController(settings: settings, editor: editor, store: HistoryStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("sim-\(UUID().uuidString)")))
        let coordinator = CaptureCoordinator(modes: [], lastCapture: LastCaptureStore(), store: settings)
        let recording = RecordingCoordinator(store: settings, selector: IdleSelector())
        let panel = CapturePanelController(modes: [], store: settings, extras: { [] }, recordButton: { PanelExtra(id: "r", symbol: "record.circle", title: "Record") {} },
                                           onDropImages: { _ in }, run: { _ in })
        let item = StatusItemController(coordinator: coordinator, recording: recording, panel: panel, store: settings, editor: editor, history: history,
                                        showHistory: {}, openSettings: {})
        let first = item.menuTitles
        #expect(first.contains("Capture Sound") && first.contains("Pin Image from Clipboard") && first.contains("Recent Videos") && first.contains("Settings…"))
        for _ in 0..<4 { item.rebuildMenu() }                                      // used to raise on the second
        #expect(item.menuTitles == first)
        settings.set(false, for: SettingID.captureSound)
        item.rebuildMenu()
        #expect(item.menuTitles == first)
    }
}

private struct IdleSelector: RegionSelecting {
    func selectRegion(on snapshots: [DisplaySnapshot], kind: RegionSelectionKind) async throws -> CaptureTarget { throw CaptureError.cancelled }
    func pickTarget(on snapshots: [DisplaySnapshot], finder: any PickTargetFinder) async throws -> CaptureTarget { throw CaptureError.cancelled }
}
