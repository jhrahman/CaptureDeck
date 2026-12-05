import AppKit
import CoreModels
import EditorEngine
import SwiftUI
import Testing
@testable import EditorUI

@MainActor
@Suite struct TranslationFlowTests {
    private func wait(_ seconds: TimeInterval = 30, until condition: () -> Bool) async {
        let end = Date().addingTimeInterval(seconds)
        while !condition(), Date() < end { try? await Task.sleep(nanoseconds: 50_000_000) }
    }

    @Test func replacingTheTextInAPictureIsOneUndoableStep() async throws {
        let driver = ToolDriver(image: RedactToolsTests.textScreenshot())
        let fake = FakeTranslator()
        fake.transform = { $0.uppercased() }
        let model = TranslationModel(settings: TranslationSettings(targetCode: "fr"), runner: fake)
        let before = driver.annotations.count

        let changed = await driver.vc.replaceTextWithTranslation(using: model)
        #expect(changed)
        #expect(fake.calls.count == 1, "all the lines go in one request")
        #expect(fake.calls[0].texts.contains { $0.contains("Account") }, "the lines of the picture were read")
        let added = driver.annotations.dropFirst(before)
        #expect(added.contains { $0.shape is SmartEraseShape }, "the old text is erased")
        let texts = added.compactMap { ($0.shape as? TextShape)?.text }
        #expect(texts.contains { $0.contains("ACCOUNT") }, "and the translation is written")
        #expect(driver.doc.undoNames.last == "Translate Text")
        driver.doc.undo()
        #expect(driver.annotations.count == before, "one Undo puts everything back")
    }

    @Test func aTranslationThatChangesNothingLeavesThePictureAlone() async throws {
        let driver = ToolDriver(image: RedactToolsTests.textScreenshot())
        let fake = FakeTranslator()
        fake.transform = { $0 }
        let model = TranslationModel(settings: TranslationSettings(targetCode: "fr"), runner: fake)
        let changed = await driver.vc.replaceTextWithTranslation(using: model)
        #expect(!changed)
        #expect(driver.annotations.isEmpty)
    }

    @Test func aFailedTranslationLeavesThePictureAloneToo() async throws {
        let driver = ToolDriver(image: RedactToolsTests.textScreenshot())
        let fake = FakeTranslator()
        fake.failure = TranslationFailure.needsDownload
        let model = TranslationModel(settings: TranslationSettings(targetCode: "fr"), runner: fake)
        let changed = await driver.vc.replaceTextWithTranslation(using: model)
        #expect(!changed)
        #expect(driver.annotations.isEmpty)
        #expect(!driver.doc.canUndo || driver.doc.undoNames.last != "Translate Text")
    }

    @Test func theTextWindowDrawsWithAndWithoutTheTranslatePanel() throws {
        let fake = FakeTranslator()
        let model = TranslationModel(settings: TranslationSettings(targetCode: "fr"), runner: fake)
        for translation in [model, nil] as [TranslationModel?] {
            let host = NSHostingView(rootView: RecognizedTextSheet(text: "Hello world", copy: { _ in }, close: {}, translation: translation))
            host.frame = NSRect(x: 0, y: 0, width: 580, height: translation == nil ? 440 : 640)
            host.layoutSubtreeIfNeeded()
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            #expect(rep.pixelsWide > 0)
        }
    }

    @Test func theTextWindowDrawsInEveryState() async throws {
        func render(_ model: TranslationModel) throws {
            let host = NSHostingView(rootView: RecognizedTextSheet(text: "Hello world", copy: { _ in }, close: {}, translation: model, replaceInPicture: { _ in }))
            host.frame = NSRect(x: 0, y: 0, width: 580, height: 700)
            host.layoutSubtreeIfNeeded()
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            #expect(rep.pixelsWide > 0)
        }
        let text = "The weather is wonderful today and the sun is shining over the whole city."
        // not translated yet
        try render(TranslationModel(settings: TranslationSettings(targetCode: "fr"), runner: FakeTranslator()))
        // working
        let slow = FakeTranslator(); slow.delay = 1_000_000_000
        let working = TranslationModel(settings: TranslationSettings(targetCode: "fr"), runner: slow)
        working.translate(text)
        try render(working)
        working.cancel()
        // done
        let ok = TranslationModel(settings: TranslationSettings(targetCode: "fr"), runner: FakeTranslator())
        ok.translate(text)
        await wait(10) { ok.phase == .done }
        try render(ok)
        // failed, with the offer to go online
        let failing = FakeTranslator(); failing.failure = TranslationFailure.needsDownload
        let failed = TranslationModel(settings: TranslationSettings(targetCode: "fr"), runner: failing)
        failed.translate(text)
        await wait(10) { if case .failed = failed.phase { true } else { false } }
        try render(failed)
        // asking about the online translator
        let asking = TranslationModel.make(settings: TranslationSettings(targetCode: "fr"), appleAvailable: false, onlineRunner: { FakeTranslator() })!
        asking.translate(text)
        await wait(10) { asking.awaitingConsent }
        try render(asking)
    }

    @Test func onThisMacTheRealTranslatorOnlyRunsWhenALanguagePackIsInstalled() async throws {
        guard #available(macOS 15.0, *) else { return }
        // Apple downloads a language only with the user's consent, in a system prompt, so a machine that has not
        // installed this pair cannot run it unattended. In that case the check is reported as skipped, not passed.
        let installed = await TranslationFlowTests.installedPair()
        guard installed else {
            print("SKIPPED: no installed translation language pack (en → es) on this Mac, so the real translator was not exercised")
            return
        }
        let bridge = AppleTranslationBridge()
        let model = TranslationModel(settings: TranslationSettings(targetCode: "es"), runner: bridge)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: Color.clear.frame(width: 200, height: 100).modifier(TranslationHost(model: model)))
        window.orderFront(nil)
        model.translate("Good morning, how are you today? The weather is lovely.")
        await wait(60) { !model.isWorking }
        #expect(model.phase == .done)
        #expect(!model.result.isEmpty && model.result != "Good morning, how are you today? The weather is lovely.")
        window.close()
    }

    @available(macOS 15.0, *)
    private static func installedPair() async -> Bool {
        let status = await AppleTranslationBridge.status(from: "en", to: "es")
        return status
    }
}
