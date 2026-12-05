import AppKit
import CoreModels
import EditorEngine
import Settings
import Testing
@testable import EditorUI

/// Stands in for Apple's translator: deterministic, instant, and records what it was asked.
@MainActor
final class FakeTranslator: TextTranslationRunner {
    var calls: [(texts: [String], source: String?, target: String)] = []
    var failure: Error?
    var supported: Set<String>?
    var delay: UInt64 = 0
    var transform: (String) -> String = { "«" + $0 + "»" }

    func translate(_ texts: [String], from source: String?, to target: String) async throws -> [String] {
        calls.append((texts, source, target))
        if delay > 0 { try await Task.sleep(nanoseconds: delay) }
        if let failure { throw failure }
        return texts.map(transform)
    }
    func supportedLanguageCodes() async -> Set<String>? { supported }
    func cancel() { cancelled += 1 }
    var onDownloadChange: ((Bool) -> Void)?
    var cancelled = 0
}

@MainActor
@Suite struct TranslationModelTests {
    private func model(_ fake: FakeTranslator, target: String = "fr", source: String? = nil, copies: Bool = false) -> TranslationModel {
        TranslationModel(settings: TranslationSettings(enabled: true, targetCode: target, sourceCode: source, copiesResult: copies), runner: fake)
    }

    private func waitForEnd(_ model: TranslationModel) async {
        let end = Date().addingTimeInterval(30)
        while model.isWorking, Date() < end { try? await Task.sleep(nanoseconds: 10_000_000) }
    }

    @Test func translatesParagraphsAndKeepsTheLayout() async {
        let fake = FakeTranslator(), m = model(fake)
        m.translate("Hello there.\n\n1,234.50\n\nThank you")
        await waitForEnd(m)
        #expect(m.phase == .done)
        #expect(m.result == "«Hello there.»\n\n1,234.50\n\n«Thank you»")
        #expect(fake.calls.count == 1 && fake.calls[0].texts == ["Hello there.", "Thank you"], "numbers are not sent")
        #expect(fake.calls[0].target == "fr")
    }

    @Test func theLanguageIsDetectedAndPassedAlong() async {
        let fake = FakeTranslator(), m = model(fake, target: "fr")
        m.translate("The weather is wonderful today and the sun is shining over the whole city.")
        await waitForEnd(m)
        #expect(m.detected == "en")
        #expect(fake.calls.first?.source == "en")
    }

    @Test func aChosenSourceWinsOverDetection() async {
        let fake = FakeTranslator(), m = model(fake, target: "fr", source: "de")
        m.translate("The weather is wonderful today and the sun is shining over the whole city.")
        await waitForEnd(m)
        #expect(fake.calls.first?.source == "de")
        #expect(m.detected == nil)
    }

    @Test func textAlreadyInTheTargetLanguageIsNotSent() async {
        let fake = FakeTranslator(), m = model(fake, target: "en")
        m.translate("The weather is wonderful today and the sun is shining over the whole city.")
        #expect(fake.calls.isEmpty)
        guard case .failed(let message) = m.phase else { Issue.record("expected a message"); return }
        #expect(message.contains("already in"))
    }

    @Test func nothingToTranslateIsSaidPlainly() {
        let fake = FakeTranslator(), m = model(fake)
        m.translate("  \n 123 \n --- ")
        guard case .failed(let message) = m.phase else { Issue.record("expected a message"); return }
        #expect(message.contains("no text"))
        #expect(fake.calls.isEmpty)
    }

    @Test func aFailureBecomesAReadableMessageAndTheModelCanTryAgain() async {
        let fake = FakeTranslator(), m = model(fake)
        fake.failure = TranslationFailure.unsupportedPair
        m.translate("The weather is wonderful today and the sun is shining over the whole city.")
        await waitForEnd(m)
        #expect(m.phase == .failed("This Mac cannot translate between these two languages."))
        fake.failure = nil
        m.translate("The weather is wonderful today and the sun is shining over the whole city.")
        await waitForEnd(m)
        #expect(m.phase == .done)
    }

    @Test func cancellingStopsTheWork() async {
        let fake = FakeTranslator(), m = model(fake)
        fake.delay = 2_000_000_000
        m.translate("The weather is wonderful today and the sun is shining over the whole city.")
        #expect(m.isWorking)
        m.cancel()
        #expect(m.phase == .idle)
        #expect(fake.cancelled == 1)
        try? await Task.sleep(nanoseconds: 100_000_000)
        #expect(m.result.isEmpty, "a cancelled translation never shows up later")
    }

    @Test func aNewRequestReplacesAnOldOne() async {
        let fake = FakeTranslator(), m = model(fake)
        fake.delay = 300_000_000
        m.translate("The weather is wonderful today and the sun is shining over the whole city.")
        fake.delay = 0
        fake.transform = { "NEW " + $0 }
        m.translate("Hola a todos, ¿cómo están ustedes el día de hoy, queridos amigos?")
        await waitForEnd(m)
        try? await Task.sleep(nanoseconds: 400_000_000)
        #expect(m.result.hasPrefix("NEW"))
    }

    @Test func theResultIsHandedOverForCopyingWhenAsked() async {
        let fake = FakeTranslator(), m = model(fake, copies: true)
        var copied: String?
        m.onResult = { copied = $0 }
        m.translate("The weather is wonderful today and the sun is shining over the whole city.")
        await waitForEnd(m)
        try? await Task.sleep(nanoseconds: 50_000_000)
        #expect(copied == "«The weather is wonderful today and the sun is shining over the whole city.»")
    }

    @Test func theMenusShowOnlyLanguagesThisMacSupports() async {
        let fake = FakeTranslator(), m = model(fake)
        fake.supported = ["en", "fr", "es", "zh-Hans"]
        await m.loadLanguages()
        #expect(Set(m.languages.map(\.code)) == ["en", "fr", "es", "zh-Hans"])
        fake.supported = nil
        let all = model(fake)
        await all.loadLanguages()
        #expect(all.languages.count == TranslationLanguage.curated.count, "unknown support keeps the whole list")
    }

    @Test func settingsFallBackWhenTheRegistryHasNoTranslationKeys() {
        let suite = "TrSettings.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(registry: SettingsRegistry([]), defaults: defaults)
        let s = TranslationSettings(store: store, startsAutomatically: true)
        #expect(s.enabled && s.startsAutomatically && s.sourceCode == nil)
        #expect(!s.targetCode.isEmpty)
        #expect(TranslationSettings(store: nil).enabled)
    }

    @Test func settingsAreReadAndSystemMeansTheMacsLanguage() {
        let suite = "TrSettings2.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let registry = SettingsRegistry([
            .init(id: TranslationSettings.enabledKey, section: .editor, title: "t", defaultValue: .bool(true), control: .toggle),
            .init(id: TranslationSettings.targetKey, section: .editor, title: "t", defaultValue: .string("system"), control: .text(placeholder: nil)),
            .init(id: TranslationSettings.sourceKey, section: .editor, title: "t", defaultValue: .string("auto"), control: .text(placeholder: nil)),
            .init(id: TranslationSettings.copyKey, section: .editor, title: "t", defaultValue: .bool(false), control: .toggle),
        ])
        let store = SettingsStore(registry: registry, defaults: defaults)
        #expect(TranslationSettings(store: store).targetCode == TranslationLanguage.forSystem().code)
        store.set("ja", for: TranslationSettings.targetKey); store.set("de", for: TranslationSettings.sourceKey); store.set(true, for: TranslationSettings.copyKey)
        let s = TranslationSettings(store: store)
        #expect(s.targetCode == "ja" && s.sourceCode == "de" && s.copiesResult)
        store.set(false, for: TranslationSettings.enabledKey)
        #expect(TranslationModel.make(settings: TranslationSettings(store: store)) == nil, "off means no translation controls at all")
    }

    private let english = "The weather is wonderful today and the sun is shining over the whole city."

    @Test func aDismissedDownloadIsReportedAsThatAndOffersTheSettings() async {
        for failure in [NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError), CancellationError() as Error] {
            let fake = FakeTranslator(), m = model(fake)
            fake.failure = failure
            m.translate(english)
            await waitForEnd(m)
            guard case .failed(let message) = m.phase else { Issue.record("expected a message for \(failure)"); continue }
            #expect(message.contains("download did not finish"), "\(message)")
            #expect(m.offersLanguageSettings)
            #expect(!m.isDownloading)
        }
    }

    @Test func pressingCancelIsNotAnErrorEvenIfTheSystemReportsCancelled() async {
        let fake = FakeTranslator(), m = model(fake)
        fake.delay = 1_000_000_000
        fake.failure = NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError)
        m.translate(english)
        m.cancel()
        try? await Task.sleep(nanoseconds: 1_300_000_000)
        #expect(m.phase == .idle)
        #expect(!m.offersLanguageSettings)
    }

    @Test func theDownloadStatusIsShownWhileALanguageIsFetched() async {
        let fake = FakeTranslator(), m = model(fake)
        m.translate(english)
        fake.onDownloadChange?(true)
        #expect(m.isDownloading)
        fake.onDownloadChange?(false)
        #expect(!m.isDownloading)
        m.cancel()                    // only the flag is under test, so nothing here waits for the translation itself
        #expect(!m.isDownloading)
    }

    @Test func aMissingLanguageOffersTheSettingsToo() async {
        let fake = FakeTranslator(), m = model(fake)
        fake.failure = TranslationFailure.needsDownload
        m.translate(english)
        await waitForEnd(m)
        #expect(m.offersLanguageSettings)
        fake.failure = TranslationFailure.alreadyInTarget("French")
        m.translate(english)
        await waitForEnd(m)
        #expect(!m.offersLanguageSettings, "a flag from an earlier failure is cleared")
    }

    @Test func unexpectedErrorsShowTheirCodeSoTheyCanBeReported() {
        let message = TranslationModel.describe(NSError(domain: "SomeDomain", code: 42, userInfo: [NSLocalizedDescriptionKey: "Something odd"]))
        #expect(message.contains("Something odd") && message.contains("SomeDomain 42"))
    }

    // MARK: Online translation

    @Test func withoutAppleTranslatorNothingIsSentUntilTheUserAgrees() async {
        let online = FakeTranslator()
        let m = TranslationModel.make(settings: TranslationSettings(targetCode: "fr"), appleAvailable: false, onlineRunner: { online })!
        m.translate(english)
        #expect(m.awaitingConsent, "the question is shown first")
        #expect(m.phase == .idle)
        #expect(online.calls.isEmpty, "and nothing has been sent")
        m.chooseOnline()
        #expect(!m.awaitingConsent && m.isOnline)
        await waitForEnd(m)
        #expect(m.phase == .done)
        #expect(online.calls.count == 1, "agreeing translates the text that was waiting")
    }

    @Test func decliningSendsNothingAndKeepsAskingNextTime() async {
        let online = FakeTranslator()
        let m = TranslationModel.make(settings: TranslationSettings(targetCode: "fr"), appleAvailable: false, onlineRunner: { online })!
        m.translate(english)
        m.declineOnline()
        #expect(!m.awaitingConsent && m.phase == .idle && online.calls.isEmpty)
        m.translate(english)
        #expect(m.awaitingConsent, "it asks again; the answer was not remembered as a yes")
    }

    @Test func theOnlineEngineInSettingsMeansTheUserAlreadyAgreed() async {
        let fake = FakeTranslator()
        let m = TranslationModel.make(settings: TranslationSettings(engine: .online, targetCode: "fr"), appleAvailable: true, onlineRunner: { fake })!
        #expect(m.isOnline)
        #expect(!m.awaitingConsent)
        #expect(m.settings.engine == .online)
    }

    @Test func offMeansNoTranslationAtAll() {
        #expect(TranslationModel.make(settings: TranslationSettings(enabled: false), appleAvailable: true) == nil)
        #expect(TranslationModel.make(settings: TranslationSettings(enabled: false, engine: .online), appleAvailable: false) == nil)
    }

    @Test func switchingToOnlineFromTheDownloadProblemIsRememberedAndRunsTheTranslation() async {
        let apple = FakeTranslator(), online = FakeTranslator()
        var saved: TranslationEngine?
        var settings = TranslationSettings(targetCode: "fr")
        settings.persistEngine = { saved = $0 }
        let m = TranslationModel(settings: settings, runner: apple, onlineRunner: { online })
        apple.failure = CancellationError()                       // what a download that cannot finish looks like
        m.translate(english)
        await waitForEnd(m)
        #expect(m.offersLanguageSettings && !m.isOnline)
        m.requestOnline(for: english)
        #expect(m.awaitingConsent)
        m.chooseOnline()
        await waitForEnd(m)
        #expect(m.isOnline && saved == .online, "the choice is saved in Settings")
        #expect(m.phase == .done && online.calls.count == 1 && !m.offersLanguageSettings)
        #expect(apple.calls.count == 1, "Apple's translator was not asked again")
    }

    @Test func theEngineSettingIsReadAndWrittenThroughTheStore() {
        let suite = "TrEngine.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let registry = SettingsRegistry([
            .init(id: TranslationSettings.engineKey, section: .editor, title: "t", defaultValue: .string("apple"), control: .text(placeholder: nil)),
        ])
        let store = SettingsStore(registry: registry, defaults: defaults)
        let settings = TranslationSettings(store: store)
        #expect(settings.engine == .apple)
        settings.persistEngine?(.online)
        #expect(TranslationSettings(store: store).engine == .online)
        store.set("nonsense", for: TranslationSettings.engineKey)
        #expect(TranslationSettings(store: store).engine == .apple, "an unknown value falls back to the private engine")
        #expect(TranslationSettings(store: nil).engine == .apple, "private by default")
    }

    @Test func onlineErrorsReachThePanelInPlainWords() async {
        let fake = FakeTranslator()
        fake.failure = OnlineTranslationError.dailyLimitReached
        let m = TranslationModel(settings: TranslationSettings(engine: .online, targetCode: "fr"), runner: fake, engine: .online)
        m.translate(english)
        await waitForEnd(m)
        guard case .failed(let message) = m.phase else { Issue.record("expected a message"); return }
        #expect(message.contains("daily limit"))
        #expect(!m.offersLanguageSettings, "a quota message has nothing to do with downloads")
    }

    @Test func errorsAreExplainedInPlainWords() {
        #expect(TranslationModel.describe(TranslationFailure.needsDownload).contains("downloaded"))
        #expect(TranslationModel.describe(TranslationFailure.nothingToTranslate).contains("no text"))
    }
}
