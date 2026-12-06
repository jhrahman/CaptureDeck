import AppKit
import CoreModels
import EditorEngine
import EditorUI
import History
import Settings
import SwiftUI
import Testing
@testable import CaptureDeck

@MainActor
@Suite(.serialized)
struct HistoryControllerTests {
    private struct Rig {
        let controller: HistoryController
        let editor: EditorStore
        let settings: SettingsStore
        let store: HistoryStore
        let cleanup: () -> Void
    }

    /// The real settings registry (so the real keys and defaults are checked), a scratch folder and a scratch preferences domain.
    private func rig(_ tweak: (SettingsStore) -> Void = { _ in }) -> Rig {
        _ = NSApplication.shared
        let suite = "HistoryControllerTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let settings = SettingsStore(registry: AppSettings.registry(modes: []), defaults: defaults)
        tweak(settings)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("hc-\(UUID().uuidString)", isDirectory: true)
        let store = HistoryStore(directory: dir)
        let editor = EditorStore(settings: settings)
        let controller = HistoryController(settings: settings, editor: editor, store: store)
        return Rig(controller: controller, editor: editor, settings: settings, store: store) {
            defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: dir)
        }
    }

    private func image() -> CapturedImage { CapturedImage(cgImage: makeImage(300, 200), scale: 2) }

    private func makeImage(_ w: Int, _ h: Int) -> CGImage {
        var data = [UInt8](repeating: 200, count: w * h * 4)
        for i in stride(from: 3, to: data.count, by: 4) { data[i] = 255 }
        return CGContext(data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
    }

    private func waitUntil(_ timeout: Double = 5, _ condition: () async -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end { if await condition() { return true }; try? await Task.sleep(nanoseconds: 30_000_000) }
        return await condition()
    }

    @Test func theDefaultsAreSensibleAndPrivate() {
        let r = rig(); defer { r.cleanup() }
        let o = r.controller.options
        #expect(o.enabled && o.keepEditable && o.flattenRedactions)
        #expect(!o.indexText, "reading text in the background is opt-in")
        #expect(o.limits == HistoryLimits(maxItems: 100, maxAgeDays: 30, maxMegabytes: 500))
        #expect(r.settings.registry.definition(for: SettingID.historyHotkey) != nil)
        #expect(r.settings.registry.sections.contains { $0.id == "history" })
    }

    @Test func aCaptureIsSavedAndGetsAnId() async {
        let r = rig(); defer { r.cleanup() }
        let id = r.controller.record(image())
        #expect(id != nil)
        let saved = await waitUntil { await r.store.count() == 1 }
        #expect(saved)
        let entry = await r.store.entry(id!)
        #expect(entry?.width == 300 && entry?.height == 200 && entry?.scale == 2)
        #expect(entry?.title.hasPrefix("Screenshot ") == true)
    }

    @Test func turningHistoryOffSavesNothing() async {
        let r = rig { $0.set(false, for: SettingID.historyEnabled) }; defer { r.cleanup() }
        #expect(r.controller.record(image()) == nil)
        try? await Task.sleep(nanoseconds: 200_000_000)
        #expect(await r.store.count() == 0)
    }

    @Test func theLimitsFromSettingsAreApplied() async {
        let r = rig { $0.set(2, for: SettingID.historyMaxItems) }; defer { r.cleanup() }
        for _ in 0..<4 { _ = r.controller.record(image()); try? await Task.sleep(nanoseconds: 60_000_000) }
        let kept = await waitUntil { await r.store.count() == 2 }
        #expect(kept, "only the two newest are kept")
    }

    @Test func editsAreKeptWithTheCaptureAndComeBack() async throws {
        let r = rig(); defer { r.cleanup() }
        let captured = image()
        let id = try #require(r.controller.record(captured))
        #expect(await waitUntil { await r.store.count() == 1 })
        let doc = EditorDocument(original: captured, title: "x")
        doc.historyID = id
        doc.addAnnotation(Annotation(shape: RectangleShape(rect: CGRect(x: 10, y: 10, width: 60, height: 40)), style: .default))
        r.controller.documentWillClose(doc)
        #expect(await waitUntil { await r.store.entry(id)?.hasProject == true })
        let reopened = try EditorDocument.openProject(at: r.store.projectURL(id))
        #expect(reopened.annotations.count == 1)
    }

    @Test func hiddenDetailsAreNotKeptWhenTheSettingSaysSo() async throws {
        let r = rig(); defer { r.cleanup() }
        let captured = image()
        let id = try #require(r.controller.record(captured))
        #expect(await waitUntil { await r.store.count() == 1 })
        let doc = EditorDocument(original: captured, title: "x")
        doc.historyID = id
        doc.addAnnotation(Annotation(shape: BlurShape(rect: CGRect(x: 10, y: 10, width: 60, height: 40)), style: .default))
        r.controller.documentWillClose(doc)
        // The entry is updated with the finished picture and has no project, so the original under the blur is not kept.
        #expect(await waitUntil { await r.store.entry(id)?.hasProject == false && FileManager.default.fileExists(atPath: r.store.imageURL(id).path) })
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(await r.store.entry(id)?.hasProject == false)
        #expect(!FileManager.default.fileExists(atPath: r.store.projectURL(id).path))
    }

    @Test func withTheSettingOffTheEditableProjectIsKeptEvenWithABlur() async throws {
        let r = rig { $0.set(false, for: SettingID.historyFlatten) }; defer { r.cleanup() }
        let captured = image()
        let id = try #require(r.controller.record(captured))
        #expect(await waitUntil { await r.store.count() == 1 })
        let doc = EditorDocument(original: captured, title: "x")
        doc.historyID = id
        doc.addAnnotation(Annotation(shape: BlurShape(rect: CGRect(x: 10, y: 10, width: 60, height: 40)), style: .default))
        r.controller.documentWillClose(doc)
        #expect(await waitUntil { await r.store.entry(id)?.hasProject == true })
    }

    @Test func aDocumentWithoutEditsOrWithoutAnEntryIsLeftAlone() async throws {
        let r = rig(); defer { r.cleanup() }
        let captured = image()
        let id = try #require(r.controller.record(captured))
        #expect(await waitUntil { await r.store.count() == 1 })
        let untouched = EditorDocument(original: captured, title: "x"); untouched.historyID = id
        r.controller.documentWillClose(untouched)
        let stray = EditorDocument(original: captured, title: "y")
        stray.addAnnotation(Annotation(shape: RectangleShape(rect: CGRect(x: 1, y: 1, width: 9, height: 9)), style: .default))
        r.controller.documentWillClose(stray)
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(await r.store.entry(id)?.hasProject == false)
        #expect(await r.store.count() == 1)
    }

    @Test func openingAnEntryOpensTheEditorWithItsHistoryId() async throws {
        let r = rig(); defer { r.cleanup() }
        let id = try #require(r.controller.record(image()))
        #expect(await waitUntil { await r.store.count() == 1 })
        let entry = try #require(await r.store.entry(id))
        r.controller.open(entry)
        #expect(await waitUntil { r.editor.openDocuments.count == 1 })
        #expect(r.editor.openDocuments.first?.historyID == id)
        #expect(r.editor.openDocuments.first?.original.scale == 2)
        r.editor.closeAllEditors()
    }

    @Test func deleteAndClearWork() async throws {
        let r = rig(); defer { r.cleanup() }
        let a = try #require(r.controller.record(image())); _ = r.controller.record(image())
        #expect(await waitUntil { await r.store.count() == 2 })
        let entry = try #require(await r.store.entry(a))
        r.controller.delete([entry])
        #expect(await waitUntil { await r.store.count() == 1 })
        r.controller.clearAll()
        #expect(await waitUntil { await r.store.count() == 0 })
    }

    @Test func theMenuListFollowsTheSettingAndTheNewestComeFirst() async throws {
        let r = rig { $0.set(2, for: SettingID.historyMenuItems) }; defer { r.cleanup() }
        for _ in 0..<3 { _ = r.controller.record(image()); try? await Task.sleep(nanoseconds: 80_000_000) }
        #expect(await waitUntil { await r.store.count() == 3 })
        await r.controller.refreshRecent()
        #expect(r.controller.recent.count == 2)
        #expect(r.controller.recent[0].date >= r.controller.recent[1].date)
    }

    @Test func theWindowShowsEntriesSearchesAndEmptiesCleanly() async throws {
        let r = rig(); defer { r.cleanup() }
        for _ in 0..<3 { _ = r.controller.record(image()) }
        #expect(await waitUntil { await r.store.count() == 3 })
        let model = HistoryModel(controller: r.controller)
        model.scheduleReload(immediately: true)
        #expect(await waitUntil { model.entries.count == 3 && model.loaded })
        model.query = "no such capture"
        #expect(await waitUntil { model.entries.isEmpty })
        #expect(model.totalCount == 3)
        model.query = ""
        #expect(await waitUntil { model.entries.count == 3 })
        // The view builds and draws without trouble, with entries and when empty.
        let host = NSHostingView(rootView: HistoryView(model: model, controller: r.controller))
        host.frame = NSRect(x: 0, y: 0, width: 900, height: 600)
        host.layoutSubtreeIfNeeded()
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        #expect(rep.pixelsWide > 0)
    }

    /// A picture of big black words on white, so the text can be read back.
    private func textImage() -> CapturedImage {
        let w = 900, h = 260
        let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(gray: 1, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        NSAttributedString(string: "HELLO WORLD", attributes: [.font: NSFont.boldSystemFont(ofSize: 110), .foregroundColor: NSColor.black]).draw(at: CGPoint(x: 30, y: 60))
        NSGraphicsContext.restoreGraphicsState()
        return CapturedImage(cgImage: context.makeImage()!, scale: 1)
    }

    @Test func rightClickActionsCopyPathsFilesAndTextAndMakeACopy() async throws {
        let r = rig(); defer { r.cleanup() }
        let id = try #require(r.controller.record(textImage()))
        #expect(await waitUntil { await r.store.count() == 1 })
        let entry = try #require(await r.store.search("").first { $0.id == id })

        r.controller.copyPath(entry)
        #expect(NSPasteboard.general.string(forType: .string) == r.store.imageURL(id).path)
        r.controller.copyFiles([entry])
        #expect((NSPasteboard.general.readObjects(forClasses: [NSURL.self]) as? [URL])?.first?.lastPathComponent == r.store.imageURL(id).lastPathComponent)

        var found: Bool?
        r.controller.copyText(entry) { found = $0 }
        #expect(await waitUntil(20) { found != nil })
        #expect(found == true && NSPasteboard.general.string(forType: .string)?.uppercased().contains("HELLO") == true)

        r.controller.duplicate(entry)
        #expect(await waitUntil { await r.store.count() == 2 })
    }
}
