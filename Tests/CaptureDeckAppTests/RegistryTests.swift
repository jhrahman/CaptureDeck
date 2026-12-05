import CaptureEngine
import CoreModels
import Settings
import Testing
@testable import CaptureDeck

@MainActor
struct AppRegistryTests {
    private var registry: SettingsRegistry { AppSettings.registry(modes: [FullScreenCaptureMode(), AllDisplaysCaptureMode(), TextCaptureMode(selector: RegionSelector(style: OverlayStyle(accent: .systemBlue)) { OverlayOptions() })]) }

    @Test func everySettingHasAUniqueId() {
        let ids = registry.definitions.map(\.id)
        #expect(Set(ids).count == ids.count, "duplicate setting ids: \(Dictionary(grouping: ids, by: { $0 }).filter { $0.value.count > 1 }.keys)")
    }

    @Test func noTwoDefaultShortcutsCollide() {
        var seen: [String: String] = [:]
        for definition in registry.definitions {
            guard case .shortcut(let shortcut?) = definition.defaultValue else { continue }
            let key = "\(shortcut.keyCode)-\(shortcut.modifiers.rawValue)"
            #expect(seen[key] == nil, "\(definition.id) and \(seen[key] ?? "") share a shortcut")
            seen[key] = definition.id
        }
    }

    @Test func theNewSettingsLiveWhereTheyShould() {
        for id in [SettingID.historyEnabled, SettingID.historyMaxItems, SettingID.historyMaxAge, SettingID.historyMaxMB, SettingID.historyMenuItems] {
            #expect(registry.definition(for: id)?.section == .history, Comment(rawValue: id))
        }
        for id in ["editor.stamps.recentCount", "editor.stamps.quickCount", "editor.stamps.skinTone", "editor.stamps.maxEdge", "editor.curvedLines"] {
            #expect(registry.definition(for: id)?.section == .editor, Comment(rawValue: id))
        }
        #expect(registry.definition(for: "editor.stamps.recent").map { if case .hidden = $0.control { true } else { false } } == true)
        #expect(registry.sections.map(\.order) == registry.sections.map(\.order).sorted())
    }

    @Test func sectionsAreInADistinctOrder() {
        let orders = registry.sections.map(\.order)
        #expect(Set(orders).count == orders.count)
    }
}
