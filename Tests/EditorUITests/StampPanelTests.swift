import AppKit
import CoreModels
import EditorEngine
import Settings
import Testing
@testable import EditorUI

@MainActor
@Suite struct StampModelTests {
    private func settingsStore(_ defaults: UserDefaults) -> SettingsStore {
        SettingsStore(registry: SettingsRegistry([
            .init(id: StampModel.recentCountKey, section: .editor, title: "t", defaultValue: .int(12), control: .stepper(0...40, unit: nil)),
            .init(id: StampModel.quickCountKey, section: .editor, title: "t", defaultValue: .int(12), control: .stepper(0...24, unit: nil)),
            .init(id: StampModel.toneKey, section: .editor, title: "t", defaultValue: .string("none"), control: .text(placeholder: nil)),
            .init(id: StampModel.maxEdgeKey, section: .editor, title: "t", defaultValue: .int(512), control: .stepper(64...1024, unit: "px")),
            .init(id: StampModel.recentKey, section: .editor, title: "t", defaultValue: .string("[]"), control: .hidden),
        ]), defaults: defaults)
    }

    private func scratch() -> (defaults: UserDefaults, store: CustomStampStore, cleanup: () -> Void) {
        let suite = "StampTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("stamps-\(UUID().uuidString)", isDirectory: true)
        return (defaults, CustomStampStore(directory: dir), { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: dir) })
    }

    private func png(_ width: Int, _ height: Int) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                   isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        return rep.representation(using: .png, properties: [:])!
    }

    @Test func recentStampsAreRememberedAndRestored() {
        let (defaults, store, cleanup) = scratch(); defer { cleanup() }
        let settings = settingsStore(defaults)
        let model = StampModel(store: store, settings: settings, defaults: defaults)
        model.choose(.emoji("🔥")); model.choose(.symbol("flag")); model.choose(.emoji("🔥"))
        #expect(model.recents.items == [.emoji("🔥"), .symbol("flag")])
        let reopened = StampModel(store: store, settings: settings, defaults: defaults)       // a new editor window
        #expect(reopened.recents.items == [.emoji("🔥"), .symbol("flag")])
    }

    @Test func recentCountOfZeroTurnsRecentsOff() {
        let (defaults, store, cleanup) = scratch(); defer { cleanup() }
        let settings = settingsStore(defaults)
        settings.set(0, for: StampModel.recentCountKey)
        let model = StampModel(store: store, settings: settings, defaults: defaults)
        model.choose(.emoji("🔥"))
        #expect(model.recents.items.isEmpty)
    }

    @Test func choosingActivatesTheStampTool() {
        let (defaults, store, cleanup) = scratch(); defer { cleanup() }
        let model = StampModel(store: store, settings: nil, defaults: defaults)
        var picked = 0
        model.onPick = { picked += 1 }
        model.choose(.emoji("🚀"))
        #expect(picked == 1)
        #expect(model.selected == .emoji("🚀"))
    }

    @Test func searchAndCategoriesFeedTheGrid() {
        let (defaults, store, cleanup) = scratch(); defer { cleanup() }
        let model = StampModel(store: store, settings: nil, defaults: defaults)
        model.category = .food
        #expect(!model.isSearching)
        #expect(model.visibleEmoji.allSatisfy { $0.category == .food })
        model.query = "rocket"
        #expect(model.isSearching)
        #expect(model.visibleEmoji.first?.emoji == "🚀")
        model.query = "zzzzqq"
        #expect(model.visibleEmoji.isEmpty)
    }

    @Test func skinToneSettingIsAppliedToWhatIsPlaced() throws {
        let (defaults, store, cleanup) = scratch(); defer { cleanup() }
        let settings = settingsStore(defaults)
        let model = StampModel(store: store, settings: settings, defaults: defaults)
        model.setTone(.dark)
        #expect(settings.string(StampModel.toneKey) == "dark")
        let thumbs = try #require(EmojiCatalog.entry(for: "👍"))
        #expect(model.display(thumbs) == "👍\u{1F3FF}")
        #expect(StampModel(store: store, settings: settings, defaults: defaults).tone == .dark)
    }

    @Test func quickRowFollowsTheSetting() {
        let (defaults, store, cleanup) = scratch(); defer { cleanup() }
        let settings = settingsStore(defaults)
        settings.set(5, for: StampModel.quickCountKey)
        #expect(StampModel(store: store, settings: settings, defaults: defaults).quickEmoji.count == 5)
        settings.set(0, for: StampModel.quickCountKey)
        #expect(StampModel(store: store, settings: settings, defaults: defaults).quickEmoji.isEmpty)
    }

    @Test func picturesFromAnEarlierVersionMoveToFiles() {
        let (defaults, store, cleanup) = scratch(); defer { cleanup() }
        defaults.set([png(8, 8)], forKey: "editor.stamps.mine")
        let model = StampModel(store: store, settings: nil, defaults: defaults)
        #expect(model.mine.count == 1)
        #expect(defaults.object(forKey: "editor.stamps.mine") == nil, "the old copy is dropped once it is safely in a file")
        #expect(store.all().count == 1)
    }

    @Test func clipboardPictureBecomesAScaledStamp() throws {
        let (defaults, store, cleanup) = scratch(); defer { cleanup() }
        let settings = settingsStore(defaults)
        settings.set(128, for: StampModel.maxEdgeKey)
        let model = StampModel(store: store, settings: settings, defaults: defaults)
        let board = NSPasteboard(name: NSPasteboard.Name("stamp-test-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()
        board.setData(png(1000, 500), forType: .png)
        #expect(model.addFromPasteboard(board))
        #expect(model.mine.count == 1)
        #expect(model.tab == .mine)
        let image = try #require(NSBitmapImageRep(data: model.mine[0]))
        #expect(max(image.pixelsWide, image.pixelsHigh) <= 128)
        guard case .image = model.selected else { Issue.record("the new stamp is not selected"); return }
        #expect(!model.addFromPasteboard(NSPasteboard(name: NSPasteboard.Name("empty-\(UUID().uuidString)"))))
    }

    @Test func removingAStampDeletesItsFile() {
        let (defaults, store, cleanup) = scratch(); defer { cleanup() }
        let model = StampModel(store: store, settings: nil, defaults: defaults)
        let data = png(16, 16)
        store.add(data)
        let reopened = StampModel(store: store, settings: nil, defaults: defaults)
        reopened.remove(data)
        #expect(reopened.mine.isEmpty)
        #expect(store.all().isEmpty)
        _ = model
    }

    @Test func editorStartsWithoutTouchingTheRealStampFolder() {
        let driver = ToolDriver()
        #expect(driver.vc.inspector.stamps.customFolder.path.hasPrefix(FileManager.default.temporaryDirectory.path))
    }
}

@MainActor
@Suite struct StampEndToEndTests {
    @Test func searchPickPlaceAndUndo() throws {
        let driver = ToolDriver()
        let stamps = driver.vc.inspector.stamps
        stamps.tab = .emoji
        stamps.query = "rocket"
        let first = try #require(stamps.visibleEmoji.first)
        stamps.choose(.emoji(stamps.display(first)))           // what pressing Return in the search field does
        #expect(driver.tool == EditorToolRegistry.stamp.id, "choosing a stamp switches to the Stamp tool")
        driver.click(CGPoint(x: 200, y: 200))
        let placed = try #require(driver.annotations.first?.shape as? StampShape)
        #expect(placed.content == .emoji("🚀"))
        driver.doc.undo()
        #expect(driver.annotations.isEmpty)
        driver.doc.redo()
        #expect(driver.annotations.count == 1)
    }
}

@MainActor
@Suite struct StampSettingsToleranceTests {
    @Test func aRegistryWithoutTheStampKeysDoesNotCrash() {
        let suite = "StampTol.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(registry: SettingsRegistry([
            .init(id: "editor.cropOnDrag", section: .editor, title: "t", defaultValue: .bool(true), control: .toggle),
        ]), defaults: defaults)
        let scratch = CustomStampStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("stamps-\(UUID().uuidString)"))
        let model = StampModel(store: scratch, settings: store, defaults: defaults)
        model.choose(.emoji("🔥"))
        model.setTone(.light)
        model.clearRecents()
        #expect(model.quickEmoji.count == 12)
    }
}
