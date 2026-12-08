import Foundation
import Settings
import Testing
@testable import CaptureDeck

@MainActor
struct UpdateQuestionTests {
    @Test func itIsAskedFromTheSecondLaunchAndOnlyOnce() {
        #expect(!UpdateController.shouldAsk(launches: 1, asked: false, automatic: false), "not on the first launch")
        #expect(UpdateController.shouldAsk(launches: 2, asked: false, automatic: false))
        #expect(UpdateController.shouldAsk(launches: 5, asked: false, automatic: false), "if it could not be shown, a later launch asks")
        #expect(!UpdateController.shouldAsk(launches: 2, asked: true, automatic: false), "never twice")
        #expect(!UpdateController.shouldAsk(launches: 2, asked: false, automatic: true), "already on: nothing to ask")
    }

    @Test func theTwoSettingsBehindItAreHiddenAndStartOff() {
        let suite = "UpdateQuestionTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(registry: AppSettings.registry(modes: []), defaults: defaults)
        #expect(store.int(SettingID.updatesLaunches) == 0 && !store.bool(SettingID.updatesAsked) && !store.bool(SettingID.updatesAutomatic))
        for id in [SettingID.updatesLaunches, SettingID.updatesAsked] { #expect(store.registry.definition(for: id)?.isVisible == false) }
    }
}
