import CoreModels
import Foundation
import Testing
@testable import Settings

private let section = SettingsSection.capture

private func registry() -> SettingsRegistry {
    SettingsRegistry([
        SettingDefinition(id: "t.flag", section: section, title: "Flag", defaultValue: .bool(true), control: .toggle),
        SettingDefinition(id: "t.count", section: section, title: "Count", defaultValue: .int(5), control: .stepper(0...10, unit: "s")),
        SettingDefinition(id: "t.level", section: section, title: "Level", defaultValue: .double(0.5), control: .slider(0...1, step: 0.1)),
        SettingDefinition(id: "t.mode", section: .output, title: "Mode", defaultValue: .string("png"),
                          control: .choice([.init("png", "PNG"), .init("jpeg", "JPEG")])),
        SettingDefinition(id: "t.name", section: .output, title: "Name", defaultValue: .string("x"), control: .text(placeholder: nil)),
        SettingDefinition(id: "t.hotkey", section: .hotkeys, title: "Hotkey", defaultValue: .shortcut(.digit(1, [.control, .shift])), control: .shortcut),
        SettingDefinition(id: "t.color", section: .editor, title: "Color", defaultValue: .string("#FFFFFFFF"), control: .color),
        SettingDefinition(id: "t.state", section: .advanced, title: "State", defaultValue: .bool(false), control: .hidden),
    ])
}

private func freshDefaults() -> (UserDefaults, () -> Void) {
    let suite = "CaptureDeckTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    return (defaults, { defaults.removePersistentDomain(forName: suite) })
}

struct RegistryTests {
    @Test func sectionsListOnlyVisibleSettingsInTabOrder() {
        // "advanced" only has a hidden setting, so it gets no tab.
        #expect(registry().sections.map(\.id) == ["capture", "hotkeys", "editor", "output"])
        #expect(registry().definitions(in: .output).map(\.id) == ["t.mode", "t.name"])
    }

    @Test func lookupByID() {
        #expect(registry().definition(for: "t.count")?.title == "Count")
        #expect(registry().definition(for: "nope") == nil)
    }
}

struct ValidationTests {
    private let r = registry()

    @Test func numbersAreClampedAndChoicesChecked() {
        #expect(r.definition(for: "t.count")!.validated(.int(99)) == .int(10))
        #expect(r.definition(for: "t.count")!.validated(.int(-4)) == .int(0))
        #expect(r.definition(for: "t.level")!.validated(.double(7)) == .double(1))
        #expect(r.definition(for: "t.level")!.validated(.double(.nan)) == .double(0.5))
        #expect(r.definition(for: "t.mode")!.validated(.string("webp")) == .string("png"))
        #expect(r.definition(for: "t.mode")!.validated(.string("jpeg")) == .string("jpeg"))
    }

    @Test func colorsAreNormalizedAndBadOnesFallBack() {
        let def = r.definition(for: "t.color")!
        #expect(def.validated(.string("#ff8000")) == .string("#FF8000FF"))
        #expect(def.validated(.string("not a color")) == .string("#FFFFFFFF"))
    }

    @Test func wrongTypeFallsBackToDefault() {
        #expect(r.definition(for: "t.flag")!.validated(.int(3)) == .bool(true))
        #expect(r.definition(for: "t.name")!.validated(.bool(false)) == .string("x"))
    }
}

@MainActor
struct StoreTests {
    @Test func startsAtDefaults() {
        let (defaults, cleanup) = freshDefaults(); defer { cleanup() }
        let store = SettingsStore(registry: registry(), defaults: defaults)
        #expect(store.bool("t.flag") && store.int("t.count") == 5 && store.double("t.level") == 0.5)
        #expect(store.string("t.mode") == "png")
        #expect(store.shortcut("t.hotkey") == .digit(1, [.control, .shift]))
        #expect(store.isDefault("t.count"))
    }

    @Test func valuesPersistAcrossStores() {
        let (defaults, cleanup) = freshDefaults(); defer { cleanup() }
        let a = SettingsStore(registry: registry(), defaults: defaults)
        a.set(false, for: "t.flag"); a.set(8, for: "t.count"); a.set(0.2, for: "t.level")
        a.set("jpeg", for: "t.mode"); a.set(.digit(7, [.command, .option]), for: "t.hotkey")
        let b = SettingsStore(registry: registry(), defaults: defaults)
        #expect(!b.bool("t.flag") && b.int("t.count") == 8 && b.double("t.level") == 0.2)
        #expect(b.string("t.mode") == "jpeg")
        #expect(b.shortcut("t.hotkey") == .digit(7, [.command, .option]))
        #expect(!b.isDefault("t.count"))
    }

    @Test func clearedShortcutPersistsAsNone() {
        let (defaults, cleanup) = freshDefaults(); defer { cleanup() }
        let a = SettingsStore(registry: registry(), defaults: defaults)
        a.set(nil as KeyShortcut?, for: "t.hotkey")
        #expect(SettingsStore(registry: registry(), defaults: defaults).shortcut("t.hotkey") == nil)
    }

    @Test func invalidValuesAreCorrectedOnWriteAndOnLoad() {
        let (defaults, cleanup) = freshDefaults(); defer { cleanup() }
        let store = SettingsStore(registry: registry(), defaults: defaults)
        store.set(500, for: "t.count")
        #expect(store.int("t.count") == 10)
        defaults.set("garbage", forKey: "t.count")          // wrong type in storage
        defaults.set("webp", forKey: "t.mode")              // unknown choice in storage
        let reloaded = SettingsStore(registry: registry(), defaults: defaults)
        #expect(reloaded.int("t.count") == 5 && reloaded.string("t.mode") == "png")
    }

    @Test func changesAreAnnouncedOnlyWhenTheValueActuallyChanges() {
        let (defaults, cleanup) = freshDefaults(); defer { cleanup() }
        let store = SettingsStore(registry: registry(), defaults: defaults)
        var seen: [String] = []
        let token = store.changes.sink { seen.append($0) }
        store.set(false, for: "t.flag")
        store.set(false, for: "t.flag")      // no change
        store.set(99, for: "t.count")        // clamps to 10: a change
        store.set(99, for: "t.count")        // clamps to 10 again: no change
        token.cancel()
        #expect(seen == ["t.flag", "t.count"])
    }

    @Test func resetRestoresDefaultsPerSettingTabAndEverything() {
        let (defaults, cleanup) = freshDefaults(); defer { cleanup() }
        let store = SettingsStore(registry: registry(), defaults: defaults)
        store.set(false, for: "t.flag"); store.set(9, for: "t.count"); store.set("jpeg", for: "t.mode"); store.set(true, for: "t.state")
        store.reset("t.flag")
        #expect(store.bool("t.flag"))
        store.reset(section: .capture)
        #expect(store.int("t.count") == 5 && store.string("t.mode") == "jpeg")   // other tab untouched
        store.resetAll()
        #expect(store.string("t.mode") == "png")
        #expect(store.bool("t.state"))      // hidden state is not reset by the user-facing reset
    }

    @Test func notesCanBeSetAndCleared() {
        let (defaults, cleanup) = freshDefaults(); defer { cleanup() }
        let store = SettingsStore(registry: registry(), defaults: defaults)
        store.setNote("In use", for: "t.hotkey")
        #expect(store.notes["t.hotkey"] == "In use")
        store.setNote(nil, for: "t.hotkey")
        #expect(store.notes["t.hotkey"] == nil)
    }
}

struct MigrationTests {
    @Test func oldPermissionFlagsMoveToStateKeysOnce() {
        let (defaults, cleanup) = freshDefaults(); defer { cleanup() }
        defaults.set(true, forKey: "permission.screenRecording.asked")
        SettingsMigration.run(on: defaults)
        #expect(defaults.bool(forKey: "state.screenRecordingAsked"))
        #expect(defaults.object(forKey: "permission.screenRecording.asked") == nil)
        #expect(defaults.integer(forKey: SettingsMigration.schemaVersionKey) == SettingsMigration.currentSchemaVersion)
        SettingsMigration.run(on: defaults)       // safe to run again
        #expect(defaults.bool(forKey: "state.screenRecordingAsked"))
    }
}

struct ShortcutConflictTests {
    private let assigned = [
        ShortcutAssignment(id: "a", title: "Capture Region", shortcut: .digit(2, [.control, .shift])),
        ShortcutAssignment(id: "b", title: "Capture Full Screen", shortcut: .digit(1, [.control, .shift])),
    ]

    @Test func detectsDuplicateInApp() {
        let c = ShortcutConflicts.check(.digit(1, [.control, .shift]), for: "a", among: assigned)
        #expect(c == .sameApp(actionTitle: "Capture Full Screen") && c?.blocksChange == true)
    }

    @Test func ignoresTheActionBeingEdited() {
        #expect(ShortcutConflicts.check(.digit(2, [.control, .shift]), for: "a", among: assigned) == nil)
    }

    @Test func warnsAboutSystemShortcutsWithoutBlocking() {
        let c = ShortcutConflicts.check(.digit(3, [.command, .shift]), for: "a", among: assigned)
        #expect(c == .system(description: "the macOS screenshot shortcut") && c?.blocksChange == false)
        #expect(ShortcutConflicts.check(.digit(9, [.control, .option]), for: "a", among: assigned) == nil)
    }

    @Test func globalShortcutNeedsAModifierOtherThanShift() {
        #expect(!ShortcutConflicts.isUsableAsGlobal(.digit(1, [])))
        #expect(!ShortcutConflicts.isUsableAsGlobal(.digit(1, [.shift])))
        #expect(ShortcutConflicts.isUsableAsGlobal(.digit(1, [.control])))
    }

    @Test func keyLabels() {
        #expect(KeyLabels.label(forKeyCode: 49, typed: " ") == "Space")
        #expect(KeyLabels.label(forKeyCode: 122, typed: nil) == "F1")
        #expect(KeyLabels.label(forKeyCode: 0, typed: "a") == "A")
        #expect(KeyLabels.label(forKeyCode: 999, typed: "") == "Key 999")
    }
}

@MainActor
struct DraftTests {
    private func fresh() -> (SettingsStore, () -> Void) {
        let suite = "CaptureDeckTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        return (SettingsStore(registry: registry(), defaults: defaults), { defaults.removePersistentDomain(forName: suite) })
    }

    @Test func draftsAreStagedAndFeaturesStillSeeTheSavedValue() {
        let (store, cleanup) = fresh(); defer { cleanup() }
        store.setDraft(false, for: "t.flag"); store.setDraft(9, for: "t.count")
        #expect(!store.draftBool("t.flag") && store.draftInt("t.count") == 9)
        #expect(store.bool("t.flag") && store.int("t.count") == 5)         // nothing has changed yet
        #expect(store.hasPending && store.pendingIDs == ["t.flag", "t.count"])
        #expect(store.isPending("t.flag") && !store.isPending("t.mode"))
    }

    @Test func applyingSavesEverythingAndAnnouncesEachChangeOnce() {
        let (store, cleanup) = fresh(); defer { cleanup() }
        var seen: [String] = []
        let token = store.changes.sink { seen.append($0) }
        store.setDraft(false, for: "t.flag"); store.setDraft("jpeg", for: "t.mode")
        let applied = store.applyPending()
        token.cancel()
        #expect(applied == ["t.flag", "t.mode"] && seen == ["t.flag", "t.mode"])
        #expect(!store.bool("t.flag") && store.string("t.mode") == "jpeg")
        #expect(!store.hasPending)
    }

    @Test func discardingLeavesSavedValuesAlone() {
        let (store, cleanup) = fresh(); defer { cleanup() }
        store.setDraft(false, for: "t.flag")
        var announced = false
        let token = store.changes.sink { _ in announced = true }
        store.discardPending()
        token.cancel()
        #expect(store.bool("t.flag") && !store.hasPending && !announced && store.draftBool("t.flag"))
    }

    @Test func puttingASettingBackToItsSavedValueUnstagesIt() {
        let (store, cleanup) = fresh(); defer { cleanup() }
        store.setDraft(8, for: "t.count")
        #expect(store.hasPending)
        store.setDraft(5, for: "t.count")                                   // the saved value again
        #expect(!store.hasPending)
    }

    @Test func draftsAreValidatedLikeSavedValues() {
        let (store, cleanup) = fresh(); defer { cleanup() }
        store.setDraft(500, for: "t.count")
        #expect(store.draftInt("t.count") == 10)
        store.setDraft("webp", for: "t.mode")                               // not an allowed choice: falls back to the default (= saved)
        #expect(!store.isPending("t.mode"))
    }

    @Test func resetsAreStagedToo() {
        let (store, cleanup) = fresh(); defer { cleanup() }
        store.set(9, for: "t.count"); store.set("jpeg", for: "t.mode")
        store.resetDraft("t.count")
        #expect(store.int("t.count") == 9 && store.draftInt("t.count") == 5)   // not applied until Apply
        store.resetDraft(section: .output)
        #expect(store.draftString("t.mode") == "png")
        store.applyPending()
        #expect(store.int("t.count") == 5 && store.string("t.mode") == "png")
        store.set(false, for: "t.flag")
        store.resetDraftAll()
        #expect(store.hasPending && !store.draftBool("t.flag") == false)
    }

    @Test func shortcutDraftsWork() {
        let (store, cleanup) = fresh(); defer { cleanup() }
        store.setDraft(KeyShortcut.digit(4, [.command]), for: "t.hotkey")
        #expect(store.draftShortcut("t.hotkey") == .digit(4, [.command]) && store.shortcut("t.hotkey") == .digit(1, [.control, .shift]))
        store.setDraft(nil as KeyShortcut?, for: "t.hotkey")
        #expect(store.draftShortcut("t.hotkey") == nil && store.isPending("t.hotkey"))
    }
}

struct SettingsSearchTests {
    private var sample: SettingsRegistry {
        SettingsRegistry([
            .init(id: "a.blink", section: .recording, group: "Menu bar" + SettingsHeading.liveSuffix, title: "Blink the red dot",
                  defaultValue: .bool(true), control: .toggle),
            .init(id: "a.fps", section: .recording, group: "Video", title: "Frame rate", help: "A screen cannot give more than its refresh rate.",
                  defaultValue: .string("60"), control: .choice([.init("60", "60 fps")])),
            .init(id: "a.format", section: .output, group: "Format", title: "Image format", defaultValue: .string("png"),
                  control: .choice([.init("png", "PNG"), .init("jpeg", "JPEG")])),
            .init(id: "a.hidden", section: .output, title: "Blink counter", defaultValue: .int(0), control: .hidden),
        ])
    }

    private func found(_ query: String) -> [String] { SettingsSearch.matches(query, in: sample).map(\.id) }

    @Test func wordsAreFoundInNamesExplanationsGroupsPagesAndChoices() {
        #expect(found("blink") == ["a.blink"])                    // hidden settings are never offered
        #expect(found("REFRESH") == ["a.fps"])
        #expect(found("menu bar") == ["a.blink"])
        #expect(found("jpeg") == ["a.format"])
        #expect(found("recording") == ["a.blink", "a.fps"])       // the page's name finds everything on it
    }

    @Test func everyWordMustMatch() {
        #expect(found("frame video") == ["a.fps"])
        #expect(found("frame jpeg").isEmpty)
        #expect(found("   ").isEmpty && found("").isEmpty)
    }

    @Test func theLiveNoteBecomesABadgeNotPartOfTheTitle() {
        #expect(SettingsHeading("Menu bar" + SettingsHeading.liveSuffix) == SettingsHeading("Menu bar" + SettingsHeading.liveSuffix))
        let live = SettingsHeading("Menu bar" + SettingsHeading.liveSuffix)
        #expect(live.title == "Menu bar" && live.isLive)
        #expect(SettingsHeading("Video").title == "Video" && !SettingsHeading("Video").isLive)
        #expect(found("apply while recording").isEmpty)
    }
}

@MainActor
struct SettingsTransferTests {
    @Test func onlyChangedVisibleSettingsAreExportedAndComeBackOnAnotherStore() throws {
        let (defaultsA, cleanA) = freshDefaults(); defer { cleanA() }
        let (defaultsB, cleanB) = freshDefaults(); defer { cleanB() }
        let a = SettingsStore(registry: registry(), defaults: defaultsA)
        a.set(false, for: "t.flag"); a.set(9, for: "t.count"); a.set("jpeg", for: "t.mode"); a.set(true, for: "t.state")
        a.set(KeyShortcut.digit(2, [.control]), for: "t.hotkey")
        let data = a.exportJSON()
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("t.flag") && text.contains("t.count") && !text.contains("t.level") && !text.contains("t.state"))     // unchanged and hidden ones stay out

        let b = SettingsStore(registry: registry(), defaults: defaultsB)
        #expect(b.importJSON(data) == 4)
        #expect(!b.bool("t.flag") && b.int("t.count") == 9 && b.string("t.mode") == "jpeg" && !b.bool("t.state"))
        #expect(b.shortcut("t.hotkey") == KeyShortcut.digit(2, [.control]))
    }

    @Test func unknownWrongTypedAndForeignFilesDoNothingHarmful() {
        let (defaults, clean) = freshDefaults(); defer { clean() }
        let store = SettingsStore(registry: registry(), defaults: defaults)
        let file = #"{"app":"CaptureDeck","version":1,"settings":{"t.flag":"yes","nope":1,"t.count":99,"t.state":true,"t.name":"hello"}}"#
        #expect(store.importJSON(Data(file.utf8)) == 2)                        // t.count (clamped) and t.name; the rest are skipped
        #expect(store.bool("t.flag") && store.int("t.count") == 10 && store.string("t.name") == "hello" && !store.bool("t.state"))
        #expect(store.importJSON(Data(#"{"app":"Other","settings":{"t.name":"x"}}"#.utf8)) == 0)
        #expect(store.importJSON(Data("not json".utf8)) == 0 && store.importJSON(Data()) == 0)
    }
}
