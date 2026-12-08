import AppKit
import CaptureEngine
import CoreModels
import EditorUI
import History
import Settings
import SwiftUI
import Testing
@testable import CaptureDeck

private let allModes = ["fullScreen", "allDisplays", "region", "activeWindow", "scrollingWindow", "windowObject", "freehand", "fixedSize", "repeatLast", "captureText"]
private let keys = ["1", "9", "2", "3", "S", "4", "5", "6", "8", "T"]

@MainActor
private func sampleModel() -> MenuPanelModel {
    let model = MenuPanelModel()
    model.captures = zip(allModes, keys).map { id, key in
        .init(id: id, title: "Capture \(id)", shortcut: KeyShortcut(keyCode: 0, modifiers: [.control, .shift], keyLabel: key))
    }
    model.recordShortcut = KeyShortcut(keyCode: 15, modifiers: [.control, .shift], keyLabel: "R")
    model.studioShortcut = KeyShortcut(keyCode: 9, modifiers: [.control, .shift], keyLabel: "V")
    model.historyShortcut = KeyShortcut(keyCode: 4, modifiers: [.control, .shift], keyLabel: "H")
    model.panelShortcut = KeyShortcut(keyCode: 29, modifiers: [.control, .shift], keyLabel: "0")
    return model
}

@MainActor
struct MenuPanelModelTests {
    @Test func everyCaptureModeHasAPlaceAndTheDesignedOrderIsKept() {
        let model = sampleModel()
        #expect(model.tiles.map(\.id) == MenuPanelModel.tileOrder && model.pills.map(\.id) == MenuPanelModel.pillOrder)
        #expect(Set((model.tiles + model.pills).map(\.id)) == Set(allModes))
        model.captures.append(.init(id: "somethingNew", title: "Something New", shortcut: nil))
        #expect(model.tiles.last?.id == "somethingNew", "a mode added later is not lost")
    }

    @Test func keycapsShowOnlyTheKeyWhenTheModifiersAreShared() {
        let model = sampleModel()
        #expect(model.modifierSymbols == "⌃⇧" && model.keycap(model.captures[0].shortcut) == "1")
        model.captures[0] = .init(id: "fullScreen", title: "Full", shortcut: KeyShortcut(keyCode: 0, modifiers: [.command], keyLabel: "F"))
        #expect(model.modifierSymbols.isEmpty && model.keycap(model.captures[0].shortcut) == "⌘F")
    }

    @Test func aBareKeyDoesWhatItsKeycapSaysAndChangesWhileRecording() {
        let model = sampleModel()
        #expect(model.action(forKey: "2") == .capture("region") && model.action(forKey: "t") == .capture("captureText"))
        #expect(model.action(forKey: "r") == .record("display") && model.action(forKey: "v") == .studio && model.action(forKey: "h") == .history)
        #expect(model.action(forKey: "0") == .togglePanel && model.action(forKey: "z") == nil)
        model.recording.phase = .recording
        #expect(model.action(forKey: "r") == .stop && model.action(forKey: "3") == .capture("activeWindow"))
        #expect(model.action(forKey: "6") == nil, "only the three screenshots offered while recording")
        model.recording.phase = .finishing
        #expect(model.action(forKey: "r") == nil && model.action(forKey: "2") == nil)
    }

    /// Draws the panel in each state. Saved as pictures when MENU_SHOTS names a folder.
    @Test func thePanelDrawsInEveryStateInBothAppearances() throws {
        _ = NSApplication.shared
        let states: [(String, (MenuPanelModel) -> Void)] = [
            ("idle", { _ in }), ("videos", { $0.recentKind = .videos }), ("history-off", { $0.historyEnabled = false }),
            ("recording", { $0.recording = .init(phase: .recording, elapsed: 42, summary: "Region  1280 × 720", hasLastRegion: true) }),
            ("paused", { $0.recording = .init(phase: .paused, elapsed: 3700, summary: "Window  800 × 600") }),
            ("starting", { $0.recording.phase = .starting }), ("finishing", { $0.recording.phase = .finishing }),
        ]
        for (name, change) in states {
            for dark in [true, false] {
                let model = sampleModel()
                change(model)
                let host = NSHostingView(rootView: MenuPanelView(model: model))
                host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                host.frame = NSRect(origin: .zero, size: host.fittingSize)
                let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                window.contentView = host
                host.layoutSubtreeIfNeeded()
                #expect(abs(host.frame.width - 380) < 1 && host.frame.height > 150 && host.frame.height < 760, "\(name) is \(host.frame.size)")
                let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: rep)
                if let folder = ProcessInfo.processInfo.environment["MENU_SHOTS"], let png = rep.representation(using: .png, properties: [:]) {
                    try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
                    try? png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
                }
            }
        }
    }
}

@MainActor
@Suite(.serialized)
struct StatusItemPanelTests {
    /// The panel's model follows the settings, and its switches change them.
    @Test func thePanelReadsTheSettingsAndItsSwitchesChangeThem() {
        _ = NSApplication.shared
        let suite = "StatusItemPanelTests.\(UUID().uuidString)"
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
        let before = item.makeModel()
        #expect(before.recording.phase == .idle && before.soundOn == settings.bool(SettingID.captureSound))
        item.perform(.toggleSound)
        #expect(settings.bool(SettingID.captureSound) != before.soundOn)
        item.perform(.appearance("light"))
        #expect(settings.string(SettingID.appearance) == "light" && item.makeModel().appearance == "light")
        #expect(!item.menu.isOpen)
    }
}

private struct IdleSelector: RegionSelecting {
    func selectRegion(on snapshots: [DisplaySnapshot], kind: RegionSelectionKind) async throws -> CaptureTarget { throw CaptureError.cancelled }
    func pickTarget(on snapshots: [DisplaySnapshot], finder: any PickTargetFinder) async throws -> CaptureTarget { throw CaptureError.cancelled }
}
