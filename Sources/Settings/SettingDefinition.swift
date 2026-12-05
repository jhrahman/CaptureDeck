import CoreModels
import Foundation

/// A tab in the Settings window. Adding a new category is just creating a new section.
public struct SettingsSection: Hashable, Sendable, Identifiable {
    public let id: String
    public let title: String
    /// SF Symbol shown on the tab.
    public let symbol: String
    public let order: Int
    /// One line under the page's title.
    public let summary: String

    public init(id: String, title: String, symbol: String, order: Int, summary: String = "") {
        self.summary = summary
        self.id = id
        self.title = title
        self.symbol = symbol
        self.order = order
    }

    public static let general = SettingsSection(id: "general", title: "General", symbol: "gearshape", order: 0, summary: "Starting up and feedback")
    public static let capture = SettingsSection(id: "capture", title: "Capture", symbol: "camera.viewfinder", order: 1, summary: "What happens when you take a screenshot")
    public static let recording = SettingsSection(id: "recording", title: "Recording", symbol: "record.circle", order: 2, summary: "Screen recording: picture, sound, controls and saving")
    public static let hotkeys = SettingsSection(id: "hotkeys", title: "Hotkeys", symbol: "keyboard", order: 3, summary: "Keyboard shortcuts that work in any app")
    public static let panel = SettingsSection(id: "panel", title: "Capture Panel", symbol: "rectangle.3.group", order: 4, summary: "The floating toolbar and its buttons")
    public static let editor = SettingsSection(id: "editor", title: "Editor", symbol: "slider.horizontal.3", order: 5, summary: "How images open, crop, resize and close")
    public static let drawing = SettingsSection(id: "drawing", title: "Draw Tools", symbol: "pencil.and.outline", order: 6, summary: "The starting look of every drawing tool")
    public static let output = SettingsSection(id: "output", title: "Output", symbol: "square.and.arrow.down", order: 7, summary: "Where screenshots are saved, and in what format")
    public static let cloud = SettingsSection(id: "cloud", title: "Cloud Upload", symbol: "icloud.and.arrow.up", order: 8, summary: "Send pictures to Google Drive or S3-compatible storage and copy the link")
    public static let history = SettingsSection(id: "history", title: "History", symbol: "clock.arrow.circlepath", order: 9, summary: "Keeping your recent captures so you can find and edit them again")
    public static let appearance = SettingsSection(id: "appearance", title: "Appearance", symbol: "paintbrush", order: 10, summary: "Light, dark or follow your Mac")
    public static let advanced = SettingsSection(id: "advanced", title: "Advanced", symbol: "wrench.and.screwdriver", order: 11, summary: "Less common options")
}

/// Everything the app knows about one setting. The Settings window, validation, reset and
/// migration are all generated from these, so a new option is one definition.
public struct SettingDefinition: Sendable, Identifiable {
    public struct Choice: Sendable, Hashable {
        public let value: String
        public let title: String
        public init(_ value: String, _ title: String) {
            self.value = value
            self.title = title
        }
    }

    public enum Control: Sendable {
        case toggle
        case stepper(ClosedRange<Int>, unit: String?)
        case slider(ClosedRange<Double>, step: Double)
        case choice([Choice])
        case text(placeholder: String?)
        case folder
        /// A color stored as "#RRGGBBAA".
        case color
        case shortcut
        /// A comma-separated list of pixel sizes, e.g. "640x480, 1280x720".
        case sizeList
        /// Stored state that is not shown in the window (last used size, "already asked" flags...).
        case hidden
        /// A row whose control the app supplies (the update status and its button). Nothing is stored for it.
        case custom(String)
    }

    /// Stable key (also the UserDefaults key). Never rename one without a migration.
    public let id: String
    public let section: SettingsSection
    /// Optional sub-heading inside the tab.
    public let group: String?
    public let title: String
    public let help: String?
    public let defaultValue: SettingValue
    public let control: Control
    /// Greys this setting out unless the named toggle setting is on.
    public let dependsOn: String?
    /// Order within its group.
    public let order: Int

    public init(
        id: String, section: SettingsSection, group: String? = nil, title: String, help: String? = nil,
        defaultValue: SettingValue, control: Control, dependsOn: String? = nil, order: Int = 0
    ) {
        self.id = id
        self.section = section
        self.group = group
        self.title = title
        self.help = help
        self.defaultValue = defaultValue
        self.control = control
        self.dependsOn = dependsOn
        self.order = order
    }

    public var isVisible: Bool {
        if case .hidden = control { return false }
        return true
    }

    /// Forces a value into what this control allows (clamps numbers, rejects unknown choices).
    public func validated(_ value: SettingValue) -> SettingValue {
        switch (control, value) {
        case (.stepper(let range, _), .int(let v)): return .int(min(max(v, range.lowerBound), range.upperBound))
        case (.slider(let range, _), .double(let v)):
            return .double(v.isNaN ? defaultValue.doubleValue : min(max(v, range.lowerBound), range.upperBound))
        case (.choice(let choices), .string(let v)): return choices.contains { $0.value == v } ? value : defaultValue
        case (.color, .string(let v)):
            // Normalize to "#RRGGBBAA"; anything that is not a color falls back to the default.
            return RGBAColor(hex: v).map { .string($0.hex) } ?? defaultValue
        default:
            // Same type as the default is required.
            return value.sameKind(as: defaultValue) ? value : defaultValue
        }
    }
}

extension SettingValue {
    var doubleValue: Double {
        if case .double(let v) = self { return v }
        return 0
    }

    func sameKind(as other: SettingValue) -> Bool {
        switch (self, other) {
        case (.bool, .bool), (.int, .int), (.double, .double), (.string, .string), (.shortcut, .shortcut): true
        default: false
        }
    }
}

/// All definitions, checked for duplicate keys.
public struct SettingsRegistry: Sendable {
    public private(set) var definitions: [SettingDefinition]
    private let byID: [String: SettingDefinition]

    public init(_ definitions: [SettingDefinition]) {
        var seen = [String: SettingDefinition]()
        for definition in definitions {
            precondition(seen[definition.id] == nil, "Duplicate setting id: \(definition.id)")
            seen[definition.id] = definition
        }
        self.definitions = definitions
        self.byID = seen
    }

    public func definition(for id: String) -> SettingDefinition? { byID[id] }

    /// Sections that have at least one visible setting, in tab order.
    public var sections: [SettingsSection] {
        Array(Set(definitions.filter(\.isVisible).map(\.section))).sorted { $0.order < $1.order }
    }

    public func definitions(in section: SettingsSection) -> [SettingDefinition] {
        definitions.filter { $0.section == section && $0.isVisible }
    }
}
