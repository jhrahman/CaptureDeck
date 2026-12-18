import AppKit
import CoreModels
import DesignSystem
import Settings
import SwiftUI

/// The Settings window content: the brand's sidebar with one entry per section, and that section's page beside it.
/// Everything on the pages is generated from the registry.
struct SettingsView: View {
    @ObservedObject var store: SettingsStore
    /// Controls the app draws itself, by the name a `.custom` setting gives.
    var customControls: [String: () -> AnyView] = [:]
    @AppStorage("settings.selectedTab") private var selectedTab = SettingsSection.general.id
    @State private var search = ""
    /// The search the results show: follows `search` a moment after typing stops, so each keystroke is not a whole page of controls.
    @State private var shownQuery = ""
    @State private var queryTask: Task<Void, Never>?
    @FocusState private var searchFocused: Bool
    @State private var confirmResetAll = false
    /// Short message shown after Apply / Revert, so there is always feedback that something happened.
    @State private var feedback: Feedback?
    @State private var clearFeedback: DispatchWorkItem?

    struct Feedback { let text: String; let good: Bool }

    static let sidebarWidth: CGFloat = 214

    private var section: SettingsSection {
        store.registry.sections.first { $0.id == selectedTab } ?? store.registry.sections.first ?? .general
    }
    /// The results page replaces the section page only once there are results to show for what was typed, so a keystroke never
    /// flashes an empty "nothing matches" page while the search catches up.
    private var isSearching: Bool { !shownQuery.isEmpty }

    var body: some View {
        HStack(spacing: 0) {
            SettingsSidebar(store: store, selected: section.id, search: $search, searchFocused: $searchFocused,
                            select: { selectedTab = $0; search = ""; searchFocused = false }, resetAll: { confirmResetAll = true })
                .frame(width: Self.sidebarWidth)
            VStack(spacing: 0) {
                if isSearching {
                    SearchPage(store: store, query: shownQuery)
                } else {
                    SectionPage(store: store, section: section).id(section.id)       // each page starts at its top
                }
                footer
            }
            .background(Color(editor: EditorTheme.background))
        }
        .environment(\.customControls, customControls)
        .ignoresSafeArea()
        .onChange(of: search) { value in
            queryTask?.cancel()
            if value.trimmingCharacters(in: .whitespaces).isEmpty { shownQuery = ""; return }
            queryTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 140_000_000)
                if !Task.isCancelled { shownQuery = value }
            }
        }
        .tint(Color(editor: EditorTheme.accent))
        .background(Color(editor: EditorTheme.background))
        .frame(minWidth: 820, minHeight: 580)
        .background {
            Button("Search Settings") { searchFocused = true }.keyboardShortcut("f", modifiers: .command).hidden()
        }
        .confirmationDialog("Reset every setting to its default?", isPresented: $confirmResetAll) {
            Button("Reset All Settings", role: .destructive) {
                store.resetDraftAll()
                show(store.hasPending ? Feedback(text: "Defaults ready: press Apply to save them", good: false)
                                      : Feedback(text: "Everything is already at its default", good: true))
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The defaults are staged. Press Apply to save them.")
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            status
            Spacer()
            Button("Revert") { revert() }
                .neutralButton()
                .disabled(!store.hasPending)
                .help("Throw away the changes you have not applied")
            Button("Apply") { apply() }
                .buttonStyle(.borderedProminent)
                .tint(Color(editor: EditorTheme.primary))
                // Return applies, except while searching, where it must not save anything by surprise.
                .keyboardShortcut(searchFocused ? nil : .defaultAction)
                .disabled(!store.hasPending)
                .help("Save the changes and start using them")
        }
        .controlSize(.large)
        .padding(.horizontal, 32)
        .frame(height: 64)
        .background(Color(editor: EditorTheme.panel))
        .overlay(alignment: .top) { Rectangle().fill(Color(editor: EditorTheme.border)).frame(height: 1) }
    }

    @ViewBuilder private var status: some View {
        if store.hasPending {
            statusLine("\(store.pending.count) unsaved \(store.pending.count == 1 ? "change" : "changes")",
                       dot: .orange, text: Color(editor: EditorTheme.text))
        } else if let feedback {
            statusLine(feedback.text, dot: feedback.good ? .green : Color(editor: EditorTheme.muted), text: Color(editor: EditorTheme.text))
                .transition(.opacity)
        } else {
            statusLine("No unsaved changes", dot: Color(editor: EditorTheme.border), text: Color(editor: EditorTheme.muted))
        }
    }

    private func statusLine(_ text: String, dot: Color, text color: Color) -> some View {
        HStack(spacing: 8) {
            Circle().fill(dot).frame(width: 8, height: 8).accessibilityHidden(true)
            Text(text).font(.system(size: 14)).foregroundStyle(color)
        }
    }

    private func apply() {
        let count = store.applyPending().count
        show(Feedback(text: "\(count) \(count == 1 ? "setting" : "settings") saved and applied", good: true))
    }

    private func revert() {
        store.discardPending()
        show(Feedback(text: "Changes discarded", good: false))
    }

    /// Shows a message for a few seconds and tells VoiceOver.
    private func show(_ message: Feedback) {
        withAnimation { feedback = message }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: message.text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        clearFeedback?.cancel()
        let work = DispatchWorkItem { withAnimation { feedback = nil } }
        clearFeedback = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5, execute: work)
    }
}

private extension View {
    /// An ordinary button, free of the window's red tint.
    func neutralButton() -> some View { tint(Color(nsColor: .labelColor)) }
}

/// A solid column: the logo, a search box and the pages. It follows light and dark mode.
private struct SettingsSidebar: View {
    @ObservedObject var store: SettingsStore
    let selected: String
    @Binding var search: String
    var searchFocused: FocusState<Bool>.Binding
    let select: (String) -> Void
    let resetAll: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                BrandMark().frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 1) {
                    Text("CaptureDeck").font(.system(size: 16, weight: .semibold)).foregroundStyle(Color(editor: EditorTheme.text))
                    Text("Settings").font(.system(size: 13)).foregroundStyle(Color(editor: EditorTheme.muted))
                }
            }
            .padding(.top, 28).padding(.horizontal, 8)      // below the window's close buttons
            .accessibilityElement(children: .combine)

            searchBox

            ScrollView(showsIndicators: false) {
                VStack(spacing: 2) {
                    ForEach(store.registry.sections) { section in
                        SidebarRow(section: section, selected: section.id == selected && search.isEmpty,
                                   changes: store.registry.definitions(in: section).filter { store.isPending($0.id) }.count) {
                            select(section.id)
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Button(action: resetAll) {
                    Label("Reset All Settings", systemImage: "arrow.counterclockwise").font(.system(size: 13))
                }
                .buttonStyle(.plain).foregroundStyle(Color(editor: EditorTheme.muted))
                Text(AppInfo.nameAndVersion).font(.system(size: 12)).foregroundStyle(Color(editor: EditorTheme.muted))
            }
            .padding(.horizontal, 8)
        }
        .padding(.horizontal, 12).padding(.bottom, 16)
        .frame(maxHeight: .infinity)
        .background(Color(editor: EditorTheme.panel))
        .overlay(alignment: .trailing) { Rectangle().fill(Color(editor: EditorTheme.border)).frame(width: 1) }
    }

    private var searchBox: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)).foregroundStyle(Color(editor: EditorTheme.muted))
            TextField("Search settings", text: $search)
                .textFieldStyle(.plain).font(.system(size: 14)).foregroundStyle(Color(editor: EditorTheme.text))
                .focused(searchFocused)
                .onExitCommand { search = "" }
                .accessibilityLabel("Search settings")
            if !search.isEmpty {
                Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Color(editor: EditorTheme.muted)) }
                    .buttonStyle(.plain).accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 12).frame(height: 36)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(editor: EditorTheme.panelRaised)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(searchFocused.wrappedValue ? Color(editor: EditorTheme.accent) : Color(editor: EditorTheme.border),
                          lineWidth: searchFocused.wrappedValue ? 2 : 1))
    }
}

private struct SidebarRow: View {
    let section: SettingsSection
    let selected: Bool
    /// How many settings on the page are changed and not applied.
    let changes: Int
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: section.symbol).font(.system(size: 14, weight: .medium)).frame(width: 20)
                Text(section.title).font(.system(size: 14, weight: .medium))
                Spacer(minLength: 4)
                if changes > 0 {
                    Text("\(changes)").font(.system(size: 11, weight: .bold)).monospacedDigit().foregroundStyle(.black)
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(Capsule().fill(Color.orange))
                        .help("\(changes) not applied yet")
                }
            }
            .foregroundStyle(Color(editor: selected ? EditorTheme.accentText : (hovering ? EditorTheme.text : EditorTheme.muted)))
            .padding(.horizontal, 12).frame(height: 40)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selected ? Color(editor: EditorTheme.selection) : (hovering ? Color(editor: EditorTheme.chip) : .clear)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A page's title with a line about it, and a button that stages the defaults for just this page.
private struct PageHeader<Accessory: View>: View {
    let symbol: String
    let title: String
    let summary: String
    @ViewBuilder let accessory: Accessory

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: symbol).font(.system(size: 21, weight: .medium)).foregroundStyle(Color(editor: EditorTheme.accentText))
                .frame(width: 48, height: 48)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(editor: EditorTheme.selection)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 24, weight: .semibold)).foregroundStyle(Color(editor: EditorTheme.text))
                    .accessibilityAddTraits(.isHeader)
                Text(summary).font(.system(size: 14)).foregroundStyle(Color(editor: EditorTheme.muted))
            }
            Spacer()
            accessory
        }
        .padding(.horizontal, 32).padding(.top, 28).padding(.bottom, 20)
        .overlay(alignment: .bottom) { Rectangle().fill(Color(editor: EditorTheme.border)).frame(height: 1) }
    }
}

/// A heading and a card holding its settings, one per row.
private struct SettingsCard: View {
    @ObservedObject var store: SettingsStore
    let title: String
    var isLive = false
    let definitions: [SettingDefinition]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !title.isEmpty {
                HStack(spacing: 10) {
                    Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Color(editor: EditorTheme.text))
                        .accessibilityAddTraits(.isHeader)
                    if isLive {
                        Text("Applies while recording").font(.system(size: 12, weight: .medium)).foregroundStyle(Color(editor: EditorTheme.accentText))
                            .padding(.horizontal, 9).padding(.vertical, 1)
                            .background(Capsule().strokeBorder(Color(editor: EditorTheme.accent)))
                            .help("These also take effect in the middle of a recording, when you press Apply.")
                    }
                }
                .padding(.leading, 2)
            }
            VStack(spacing: 0) {
                ForEach(Array(definitions.enumerated()), id: \.element.id) { index, definition in
                    if index > 0 { Rectangle().fill(Color(editor: EditorTheme.border)).frame(height: 1) }
                    SettingRow(store: store, definition: definition)
                }
            }
            .background(Color(editor: EditorTheme.panel))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color(editor: EditorTheme.border)))
        }
    }
}

/// The settings of one section, grouped under headings, in the order they were registered.
private func grouped(_ definitions: [SettingDefinition]) -> [(group: String, definitions: [SettingDefinition])] {
    let groups = Dictionary(grouping: definitions, by: { $0.group ?? "" })
    let headings = definitions.reduce(into: [String]()) { if !$0.contains($1.group ?? "") { $0.append($1.group ?? "") } }
    return headings.map { ($0, (groups[$0] ?? []).sorted { $0.order < $1.order }) }
}

private struct SectionPage: View {
    @ObservedObject var store: SettingsStore
    let section: SettingsSection

    var body: some View {
        let definitions = store.registry.definitions(in: section)
        VStack(spacing: 0) {
            PageHeader(symbol: section.symbol, title: section.title, summary: section.summary) {
                Button("Reset This Page") { store.resetDraft(section: section) }
                    .neutralButton()
                    .disabled(definitions.allSatisfy { store.isDraftDefault($0.id) })
                    .help("Put this page's settings back to their defaults (then press Apply)")
            }
            ScrollView {
                // Only the cards in sight are built: a page such as Draw Tools has well over a hundred rows, and building them all
                // made it slow to open and every change on it stutter.
                LazyVStack(spacing: 28) {
                    ForEach(grouped(definitions), id: \.group) { entry in
                        let heading = SettingsHeading(entry.group)
                        SettingsCard(store: store, title: heading.title, isLive: heading.isLive, definitions: entry.definitions)
                    }
                    if section.id == SettingsSection.general.id { SettingsTransferCard(store: store) }
                }
                .frame(maxWidth: 760)
                .padding(.horizontal, 32).padding(.vertical, 24)
                .frame(maxWidth: .infinity)
            }
        }
    }
}

/// Matches from every page, each card named after where it lives.
private struct SearchPage: View {
    @ObservedObject var store: SettingsStore
    let query: String

    var body: some View {
        let matches = SettingsSearch.matches(query, in: store.registry)
        // The backup card is not a registered setting, so the search is told about it separately.
        let transfer = SettingsTransferCard.matches(query)
        let found = matches.count + (transfer ? 1 : 0)
        VStack(spacing: 0) {
            PageHeader(symbol: "magnifyingglass", title: "Search",
                       summary: found == 0 ? "Nothing matches “\(query)”" : "\(found) \(found == 1 ? "setting" : "settings") found") {
                EmptyView()
            }
            ScrollView {
                LazyVStack(spacing: 28) {
                    ForEach(store.registry.sections) { section in
                        ForEach(grouped(matches.filter { $0.section == section }), id: \.group) { entry in
                            let heading = SettingsHeading(entry.group)
                            SettingsCard(store: store, title: heading.title.isEmpty ? section.title : "\(section.title)  ›  \(heading.title)",
                                         isLive: heading.isLive, definitions: entry.definitions)
                        }
                    }
                    if transfer { SettingsTransferCard(store: store, title: "General  ›  Backup and transfer") }
                    if found == 0 {
                        Text("Try a shorter word, such as “sound”, “color” or “folder”.").font(.callout).foregroundStyle(.secondary).padding(.top, 30)
                    }
                }
                .frame(maxWidth: 760)
                .padding(.horizontal, 32).padding(.vertical, 24)
                .frame(maxWidth: .infinity)
            }
        }
    }
}

/// The views the app supplies for `.custom` settings, reachable from any row.
private struct CustomControlsKey: EnvironmentKey { nonisolated(unsafe) static let defaultValue: [String: () -> AnyView] = [:] }
private extension EnvironmentValues {
    var customControls: [String: () -> AnyView] {
        get { self[CustomControlsKey.self] }
        set { self[CustomControlsKey.self] = newValue }
    }
}

private struct SettingRow: View {
    @ObservedObject var store: SettingsStore
    let definition: SettingDefinition
    @Environment(\.customControls) private var customControls

    var body: some View {
        let enabled = definition.dependsOn.map { store.draftBool($0) } ?? true
        let changed = store.isPending(definition.id)
        // The control sits beside the text while the text keeps a readable width; a wide control goes underneath instead.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 14) {
                label(changed: changed).frame(minWidth: 260, idealWidth: 260, maxWidth: .infinity, alignment: .leading)
                control
            }
            VStack(alignment: .leading, spacing: 8) {
                label(changed: changed)
                control
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // A setting that depends on a switch sits a step in from it.
        .padding(.leading, definition.dependsOn == nil ? 0 : 20)
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .frame(minHeight: 52)
        .background(changed ? Color.orange.opacity(0.07) : .clear)
        .opacity(enabled ? 1 : 0.45)
        .disabled(!enabled)
    }

    private var id: String { definition.id }

    private func label(changed: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(definition.title).font(.system(size: 14, weight: .medium)).foregroundStyle(Color(editor: EditorTheme.text))
                    .fixedSize(horizontal: false, vertical: true)
                // Marks a row changed since the last Apply.
                if changed {
                    Circle().fill(Color.orange).frame(width: 7, height: 7).help("Changed: press Apply to save")
                        .accessibilityLabel("Changed, not applied yet")
                }
            }
            if let help = definition.help {
                Text(help).font(.system(size: 13)).foregroundStyle(Color(editor: EditorTheme.muted)).lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let note = store.notes[definition.id] {
                Text(note).font(.system(size: 13)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Every control carries its setting's name for VoiceOver; the visible name is the row's own text.
    @ViewBuilder private var control: some View {
        switch definition.control {
        case .toggle:
            Toggle(definition.title, isOn: Binding(get: { store.draftBool(id) }, set: { store.setDraft($0, for: id) }))
                .labelsHidden().toggleStyle(.switch).controlSize(.small)

        case .stepper(let range, let unit):
            HStack(spacing: 8) {
                Text(unit.map { "\(store.draftInt(id)) \($0)" } ?? "\(store.draftInt(id))").monospacedDigit().fixedSize()
                Stepper(definition.title, value: Binding(get: { store.draftInt(id) }, set: { store.setDraft($0, for: id) }), in: range)
                    .labelsHidden()
            }

        case .slider(let range, let step):
            HStack(spacing: 8) {
                Slider(value: Binding(get: { store.draftDouble(id) }, set: { store.setDraft($0, for: id) }), in: range) { editing in
                    // Snapped when let go, which avoids a row of tick marks under the track.
                    if !editing { store.setDraft((store.draftDouble(id) / step).rounded() * step, for: id) }
                }
                .frame(width: 160).accessibilityLabel(definition.title)
                Text("\(Int((store.draftDouble(id) * 100).rounded()))%").foregroundStyle(.secondary).monospacedDigit().frame(width: 40, alignment: .trailing)
            }

        case .choice(let choices) where choices.count > 40:
            // Hundreds of fonts: the menu is filled only when it is opened.
            LongMenu(title: definition.title, choices: choices, selection: store.draftString(id)) { store.setDraft($0, for: id) }
                .fixedSize()

        case .choice(let choices):
            Picker(definition.title, selection: Binding(get: { store.draftString(id) }, set: { store.setDraft($0, for: id) })) {
                ForEach(choices, id: \.value) { Text($0.title).tag($0.value) }
            }
            .labelsHidden().fixedSize()

        case .text(let placeholder):
            TextField(placeholder ?? "", text: Binding(get: { store.draftString(id) }, set: { store.setDraft($0, for: id) }))
                .textFieldStyle(.roundedBorder).frame(width: 240).accessibilityLabel(definition.title)

        case .sizeList:
            TextField("640x480, 1280x720", text: Binding(get: { store.draftString(id) }, set: { store.setDraft($0, for: id) }))
                .textFieldStyle(.roundedBorder).frame(width: 250).accessibilityLabel(definition.title)

        case .folder:
            HStack(spacing: 8) {
                Label(abbreviated(store.draftString(id)), systemImage: "folder")
                    .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary).frame(maxWidth: 260).fixedSize(horizontal: true, vertical: false)
                    .help(store.draftString(id))
                Button("Choose") { chooseFolder() }.neutralButton()
            }

        case .color:
            ColorPicker(definition.title, selection: Binding(
                get: { Self.swiftUIColor(from: store.draftString(id)) },
                set: { store.setDraft(Self.hex(from: $0), for: id) }), supportsOpacity: true)
                .labelsHidden()

        case .shortcut:
            HStack(spacing: 6) {
                ShortcutRecorder(shortcut: store.draftShortcut(id)) { commitShortcut($0) }
                    .frame(width: 150, height: 26)
                Button { store.setNote(nil, for: id); store.resetDraft(id) } label: { Image(systemName: "arrow.uturn.backward") }
                    .buttonStyle(.borderless)
                    .help("Restore the default shortcut")
                    .accessibilityLabel("Restore the default shortcut for \(definition.title)")
                    .opacity(store.isDraftDefault(id) ? 0 : 1)
                    .disabled(store.isDraftDefault(id))
            }

        case .hidden:
            EmptyView()

        case .custom(let key):
            if let make = customControls[key] { make() }
        }
    }

    private static func swiftUIColor(from hex: String) -> Color {
        let c = RGBAColor(hex: hex) ?? .white
        return Color(.sRGB, red: c.red, green: c.green, blue: c.blue, opacity: c.alpha)
    }

    private static func hex(from color: Color) -> String {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? .white
        return RGBAColor(red: ns.redComponent, green: ns.greenComponent, blue: ns.blueComponent, alpha: ns.alphaComponent).hex
    }

    private func abbreviated(_ path: String) -> String { (path as NSString).abbreviatingWithTildeInPath }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = URL(fileURLWithPath: (store.draftString(id) as NSString).expandingTildeInPath)
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url { store.setDraft(url.path, for: id) }
    }

    /// Applies a recorded shortcut unless another CaptureDeck action already uses it.
    private func commitShortcut(_ shortcut: KeyShortcut?) {
        guard let shortcut else {
            store.setNote(nil, for: id)
            store.setDraft(nil as KeyShortcut?, for: id)
            return
        }
        let assignments: [ShortcutAssignment] = store.registry.definitions.compactMap { d in
            guard case .shortcut = d.control, let s = store.draftShortcut(d.id) else { return nil }
            return ShortcutAssignment(id: d.id, title: d.title, shortcut: s)
        }
        let conflict = ShortcutConflicts.check(shortcut, for: id, among: assignments)
        if let conflict, conflict.blocksChange {
            store.setNote(conflict.message + " Choose a different shortcut.", for: id)
            NSSound.beep()
            return
        }
        store.setNote(conflict?.message, for: id)     // a system-shortcut warning; the app may replace it with a registration error
        store.setDraft(shortcut, for: id)
    }
}

/// A pop-up menu for very long lists. It holds only the chosen item until it is clicked, so a page of them costs next to nothing.
private struct LongMenu: NSViewRepresentable {
    let title: String
    let choices: [SettingDefinition.Choice]
    let selection: String
    let choose: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.menu?.delegate = context.coordinator
        button.target = context.coordinator
        button.action = #selector(Coordinator.picked(_:))
        button.setContentHuggingPriority(.required, for: .horizontal)
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.owner = self
        context.coordinator.button = button
        button.setAccessibilityLabel(title)
        if button.titleOfSelectedItem != name(of: selection) {
            button.removeAllItems()
            button.addItem(withTitle: name(of: selection))
            button.lastItem?.representedObject = selection
        }
    }

    private func name(of value: String) -> String { choices.first { $0.value == value }?.title ?? value }

    @MainActor
    final class Coordinator: NSObject, NSMenuDelegate {
        var owner: LongMenu?
        weak var button: NSPopUpButton?

        func menuNeedsUpdate(_ menu: NSMenu) {
            guard let owner, let button, menu.numberOfItems < owner.choices.count else { return }
            menu.removeAllItems()
            var chosen: NSMenuItem?
            for choice in owner.choices {
                let item = NSMenuItem(title: choice.title, action: nil, keyEquivalent: "")
                item.representedObject = choice.value
                menu.addItem(item)
                if choice.value == owner.selection { chosen = item }
            }
            button.select(chosen)
        }

        @objc func picked(_ sender: NSPopUpButton) {
            if let value = sender.selectedItem?.representedObject as? String { owner?.choose(value) }
        }
    }
}
