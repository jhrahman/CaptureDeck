import AppKit
import SwiftUI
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
    var installed = false
    func isInstalled(from source: String?, to target: String, sample: String) async -> Bool { installed }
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

    private func waitFor(_ condition: () -> Bool) async {
        let end = Date().addingTimeInterval(30)
        while !condition(), Date() < end { try? await Task.sleep(nanoseconds: 10_000_000) }
    }

    @Test func withoutAppleTranslatorNothingIsSentUntilTheUserAgrees() async {
        let online = FakeTranslator()
        let m = TranslationModel.make(settings: TranslationSettings(targetCode: "fr"), appleAvailable: false, onlineRunner: { online })!
        m.translate(english)
        await waitFor { m.awaitingConsent }
        #expect(m.awaitingConsent, "the question is shown first")
        #expect(m.phase == .idle)
        #expect(online.calls.isEmpty, "and nothing has been sent")
        m.chooseOnline()
        await waitFor { m.phase == .done }
        #expect(m.phase == .done && m.isOnline)
        #expect(online.calls.count == 1, "agreeing translates the text that was waiting")
    }

    @Test func decliningSendsNothingAndKeepsAskingNextTime() async {
        let online = FakeTranslator()
        let m = TranslationModel.make(settings: TranslationSettings(targetCode: "fr"), appleAvailable: false, onlineRunner: { online })!
        m.translate(english)
        await waitFor { m.awaitingConsent }
        m.declineOnline()
        #expect(!m.awaitingConsent && m.phase == .idle && online.calls.isEmpty)
        m.translate(english)
        await waitFor { m.awaitingConsent }
        #expect(m.awaitingConsent, "it asks again; the answer was not remembered as a yes")
    }

    // MARK: Automatic: Apple when the language is installed, otherwise online

    private func automatic(installed: Bool, agreed: Bool, appleFails: Error? = nil, persist: ((Bool) -> Void)? = nil)
        -> (TranslationModel, apple: FakeTranslator, online: FakeTranslator) {
        let apple = FakeTranslator(), online = FakeTranslator()
        apple.installed = installed
        apple.failure = appleFails
        apple.transform = { "APPLE:" + $0 }
        online.transform = { "ONLINE:" + $0 }
        var settings = TranslationSettings(engine: .automatic, onlineAgreed: agreed, targetCode: "fr")
        if let persist { settings.persistOnlineAgreed = { persist($0) } }
        let m = TranslationModel.make(settings: settings, appleRunner: { apple }, onlineRunner: { online })!
        return (m, apple, online)
    }

    @Test func automaticUsesApplesTranslatorPrivatelyWhenTheLanguageIsInstalled() async {
        let (m, apple, online) = automatic(installed: true, agreed: false)
        m.translate(english)
        await waitFor { m.phase == .done }
        #expect(m.result == "APPLE:\(english)")
        #expect(!m.isOnline && !m.awaitingConsent)
        #expect(apple.calls.count == 1 && online.calls.isEmpty, "nothing left the Mac, and nobody was asked")
    }

    @Test func automaticNeverTouchesApplesDownloadWhenTheLanguageIsNotInstalled() async {
        let (m, apple, online) = automatic(installed: false, agreed: true)
        m.translate(english)
        await waitFor { m.phase == .done }
        #expect(m.result == "ONLINE:\(english)" && m.isOnline)
        #expect(apple.calls.isEmpty, "Apple's translator, and its download prompt, was never asked")
        #expect(online.calls.count == 1)
    }

    @Test func theFirstTimeAnUninstalledLanguageIsNeededTheUserIsAskedOnceAndItIsRemembered() async {
        var remembered = false
        let (m, apple, online) = automatic(installed: false, agreed: false, persist: { remembered = $0 })
        m.translate(english)
        await waitFor { m.awaitingConsent }
        #expect(m.awaitingConsent && m.phase == .idle)
        #expect(online.calls.isEmpty && apple.calls.isEmpty, "nothing is sent before the yes")
        m.chooseOnline()
        await waitFor { m.phase == .done }
        #expect(m.result == "ONLINE:\(english)")
        #expect(remembered, "the agreement is saved")
        #expect(m.onlineAgreed)
        m.translate("Another sentence that is written in plain English for the second request.")
        await waitFor { m.phase == .done && online.calls.count == 2 }
        #expect(!m.awaitingConsent && online.calls.count == 2, "the second time nobody is asked")
    }

    @Test func ifApplesTranslatorFailsAutomaticFallsBackOnline() async {
        let (m, apple, online) = automatic(installed: true, agreed: true, appleFails: TranslationFailure.unsupportedPair)
        m.translate(english)
        await waitFor { m.phase == .done }
        #expect(m.result == "ONLINE:\(english)")
        #expect(apple.calls.count == 1 && online.calls.count == 1)
        #expect(m.isOnline, "and the panel says it was translated online")
    }

    @Test func ifApplesTranslatorFailsAndTheUserHasNotAgreedTheyAreAskedInsteadOfSeeingAnError() async {
        let (m, _, online) = automatic(installed: true, agreed: false, appleFails: CancellationError())
        m.translate(english)
        await waitFor { m.awaitingConsent }
        #expect(m.awaitingConsent && m.phase == .idle)
        #expect(online.calls.isEmpty)
    }

    @Test func pressingCancelDuringAnAutomaticTranslationDoesNotFallBackOnline() async {
        let (m, apple, online) = automatic(installed: true, agreed: true)
        apple.delay = 2_000_000_000
        m.translate(english)
        await waitFor { apple.calls.count == 1 }
        m.cancel()
        try? await Task.sleep(nanoseconds: 300_000_000)
        #expect(m.phase == .idle && online.calls.isEmpty)
    }

    @Test func automaticOnAnOlderMacIsOnlineAfterAskingOnce() async {
        let online = FakeTranslator()
        let m = TranslationModel.make(settings: TranslationSettings(engine: .automatic, targetCode: "fr"), appleAvailable: false, onlineRunner: { online })!
        #expect(m.isOnline)
        m.translate(english)
        await waitFor { m.awaitingConsent }
        #expect(m.awaitingConsent && online.calls.isEmpty)
    }

    @Test func theDefaultIsAutomaticAndNothingIsAgreedYet() {
        let s = TranslationSettings()
        #expect(s.engine == .automatic && !s.onlineAgreed)
        #expect(TranslationEngine.automatic.title.contains("Automatic"))
        #expect(TranslationEngine.allCases.first == .automatic, "it is the first choice in the menu")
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
        #expect(TranslationSettings(store: store).engine == .automatic, "an unknown value falls back to Automatic")
        #expect(TranslationSettings(store: nil).engine == .automatic)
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

    // MARK: Detected language, and a window that follows the translation

    private let german = "Mein Wecker klingelt um sieben Uhr und ich stehe um fünf nach sieben auf."

    @Test func theLanguageIsDetectedBeforeAnythingIsTranslated() {
        let m = model(FakeTranslator())
        #expect(m.originalLanguage == nil)
        m.refreshDetection(for: german)
        #expect(m.detected == "de")
        #expect(m.originalLanguage?.code == "de" && m.originalLanguage?.wasDetected == true)
        #expect(!m.name(of: "de").isEmpty && m.name(of: "de") != "de", "it has a readable name, not just the code")
    }

    @Test func aLanguageChosenByHandReplacesTheDetectedOne() {
        let m = model(FakeTranslator())
        m.refreshDetection(for: german)
        m.source = "fr"
        m.refreshDetection(for: german)
        #expect(m.detected == nil)
        #expect(m.originalLanguage?.code == "fr" && m.originalLanguage?.wasDetected == false, "a chosen language is not shown as detected")
        m.source = nil
        m.refreshDetection(for: german)
        #expect(m.originalLanguage?.wasDetected == true, "going back to Detect brings the detection back")
    }

    @Test func tooLittleTextGivesNoDetectedLanguageAndChangingTheTextUpdatesIt() {
        let m = model(FakeTranslator())
        m.refreshDetection(for: "12 34")
        #expect(m.originalLanguage == nil)
        m.refreshDetection(for: german)
        #expect(m.detected == "de")
        m.refreshDetection(for: "The weather is wonderful today and the sun is shining over the whole city.")
        #expect(m.detected == "en")
    }

    @Test func theDetectedLanguageStaysAfterTranslating() async {
        let fake = FakeTranslator(), m = model(fake, target: "en")
        m.refreshDetection(for: german)
        m.translate(german)
        await waitForEnd(m)
        #expect(m.phase == .done)
        #expect(m.originalLanguage?.code == "de")
    }

    @Test func aViewHoldingTheModelIsRedrawnWhenTheTranslationFinishes() async throws {
        // This is what keeps "Copy Translation" greyed out forever when it is missing: the window must follow the model.
        let m = model(FakeTranslator())
        var seen: [TranslationModel.Phase] = []
        let host = NSHostingView(rootView: ObservingModel(model: m) { model -> Text in
            seen.append(model.phase)
            return Text("x")
        })
        host.frame = NSRect(x: 0, y: 0, width: 50, height: 20)
        host.layoutSubtreeIfNeeded()
        #expect(seen.last == .idle)
        m.translate(english)
        await waitFor { seen.last == .done }
        #expect(seen.contains(.working) || seen.last == .done)
        #expect(seen.last == .done, "the content saw the finished translation")
    }

    @Test func errorsAreExplainedInPlainWords() {
        #expect(TranslationModel.describe(TranslationFailure.needsDownload).contains("downloaded"))
        #expect(TranslationModel.describe(TranslationFailure.nothingToTranslate).contains("no text"))
    }
}
