import AppKit
import CoreModels
import DesignSystem
import EditorEngine
import SwiftUI

@MainActor
final class ToolRibbonModel: ObservableObject {
    @Published var selectedID = ""
    @Published var tab = EditorTab.annotate
    /// Whether the picture has been saved as a project, shown at the right of the tab strip.
    @Published var showsProjectNote = true
    /// Beautify is switched on for this picture (the tab shows a dot, so it is not forgotten on other tabs).
    @Published var beautifyOn = false
    var onSelect: ((EditorToolDescriptor) -> Void)?
    var onTab: ((EditorTab) -> Void)?
    var onAction: ((RibbonAction) -> Void)?
}

/// The tabs and the tool row above the picture. Annotate, Redact, Image and Beautify each show only their own tools, so a window
/// of any normal width holds them all; Select, Area and Lasso stay pinned at the left of every tab. In a window narrower than a
/// row, the row scrolls, with arrows at the ends to reach the rest.
struct ToolRibbonView: View {
    /// Select, Area and Lasso are in every tab but Beautify, whose preview of the finished picture cannot be selected on.
    static func showsSelectionTools(on tab: EditorTab) -> Bool { tab != .beautify }

    /// The tooltip (and VoiceOver label) of a tool's button. The picked tool says how to put it down.
    static func tooltip(_ tool: EditorToolDescriptor, selected: Bool) -> String {
        let name = tool.key.isEmpty ? tool.title : "\(tool.title)  (\(tool.key.uppercased()))"
        return selected && !EditorToolRegistry.pinned.contains { $0.id == tool.id } ? name + " · click again to deselect" : name
    }

    @ObservedObject var model: ToolRibbonModel
    @ObservedObject var beautify: BeautifyModel
    @State private var contentWidth: CGFloat = 0
    @State private var stripWidth: CGFloat = 10_000

    static let buttonSize = CGSize(width: 58, height: 58)
    private static let dividerWidth: CGFloat = 17            // the line and the space around it
    static let tabStripHeight: CGFloat = 44
    static let rowHeight: CGFloat = 70
    static let height: CGFloat = tabStripHeight + rowHeight

    /// The width the widest tab's row needs: the buttons, the 2 pt gaps, the dividers and the side padding.
    static var rowWidth: CGFloat {
        let widest = EditorToolRegistry.widestRibbonItems
        let insideGroups = max(widest.buttons - widest.groups, 0)               // 2 pt between neighbouring buttons
        let dividers = max(widest.groups - 1, 0)                                // each: the line, its padding and a gap either side
        return CGFloat(widest.buttons) * buttonSize.width + CGFloat(insideGroups) * 2 + CGFloat(dividers) * (dividerWidth + 4) + 24 + 8
    }

    var body: some View {
        VStack(spacing: 0) {
            tabStrip
            toolRow
        }
        .background(Color(editor: EditorTheme.panel))
        .overlay(alignment: .bottom) { Rectangle().fill(Color(editor: EditorTheme.border)).frame(height: 1) }
    }

    // MARK: Tab strip

    private var tabStrip: some View {
        HStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(EditorTab.allCases) { tab in
                    TabButton(title: tab.title, selected: model.tab == tab, badge: tab == .beautify && model.beautifyOn) { model.onTab?(tab) }
                }
            }
            Spacer(minLength: 12)
            if model.showsProjectNote && stripWidth > 860 {
                HStack(spacing: 8) {
                    Circle().fill(Color(red: 0.18, green: 0.75, blue: 0.44)).frame(width: 7, height: 7)
                    Text("Editable project · every annotation stays editable").font(.system(size: 12)).lineLimit(1)
                }
                .foregroundStyle(Color(editor: EditorTheme.muted))
                .padding(.horizontal, 12).padding(.vertical, 4)
                .overlay(Capsule().strokeBorder(Color(editor: EditorTheme.border)))
                .help("Save as a project (.deck) and every annotation stays editable when you open it again")
            }
        }
        .padding(.horizontal, 16)
        .frame(height: Self.tabStripHeight)
        .background(GeometryReader { proxy in Color.clear.onAppear { stripWidth = proxy.size.width }.onChange(of: proxy.size.width) { stripWidth = $0 } })
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Ribbon tabs")
    }

    // MARK: Tool row

    private var toolRow: some View {
        GeometryReader { geometry in
            let overflows = contentWidth > geometry.size.width + 4
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 2) {
                        if !Self.showsSelectionTools(on: model.tab) {
                            // Beautify shows a finished preview that cannot be selected on, so it has no selection tools: only the looks.
                            looksRow.id(0)
                        } else {
                            HStack(spacing: 2) {
                                ForEach(EditorToolRegistry.pinned) { tool in
                                    RibbonButton(item: .tool(tool), selected: model.selectedID == tool.id) { model.onSelect?(tool) }
                                }
                            }
                            .id(0)
                            .accessibilityElement(children: .contain).accessibilityLabel("Select")
                            let groups = EditorToolRegistry.ribbon(for: model.tab)
                            ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
                                divider
                                HStack(spacing: 2) {
                                    ForEach(group) { item in
                                        RibbonButton(item: item, selected: isSelected(item)) { choose(item) }
                                    }
                                }
                                .id(index + 1)
                                .accessibilityElement(children: .contain)
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .background(GeometryReader { Color.clear.preference(key: RibbonWidthKey.self, value: $0.size.width) })
                    .frame(minWidth: geometry.size.width)          // centred when the window is wider than the row
                    .frame(height: Self.rowHeight)
                }
                .onPreferenceChange(RibbonWidthKey.self) { contentWidth = $0 }
                .overlay(alignment: .leading) {
                    if overflows { arrow("chevron.left", "Show the first tools") { withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(0, anchor: .leading) } } }
                }
                .overlay(alignment: .trailing) {
                    if overflows {
                        arrow("chevron.right", "Show the last tools") {
                            withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(max(EditorToolRegistry.ribbon(for: model.tab).count, 0), anchor: .trailing) }
                        }
                    }
                }
            }
        }
        .frame(height: Self.rowHeight)
    }

    private var divider: some View {
        Rectangle().fill(Color(editor: EditorTheme.border)).frame(width: 1, height: 34).padding(.horizontal, 8).accessibilityHidden(true)
    }

    private func isSelected(_ item: RibbonItem) -> Bool {
        if case .tool(let tool) = item { return model.selectedID == tool.id }
        return false
    }

    private func choose(_ item: RibbonItem) {
        switch item {
        case .tool(let tool): model.onSelect?(tool)
        case .action(let action): model.onAction?(action)
        }
    }

    /// Beautify's row: a look is one click.
    private var looksRow: some View {
        HStack(spacing: 2) {
            ForEach(BeautifyStyle.looks) { look in
                LookButton(name: look.name, colors: look.swatch, selected: beautify.activeLook == look.name) { beautify.apply(look: look) }
            }
            ForEach(beautify.savedLooks) { saved in
                LookButton(name: saved.name, colors: nil, selected: beautify.activeLook == saved.name) { beautify.apply(saved: saved) }
            }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Looks")
    }

    private func arrow(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color(editor: EditorTheme.text))
                .frame(width: 26, height: 40)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(editor: EditorTheme.panel)))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color(editor: EditorTheme.border)))
                .shadow(color: .black.opacity(0.18), radius: 4)
        }
        .buttonStyle(.plain).padding(.horizontal, 4).help(label).accessibilityLabel(label)
    }
}

private struct RibbonWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct TabButton: View {
    let title: String
    let selected: Bool
    var badge = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                if badge { Circle().fill(Color(editor: EditorTheme.accent)).frame(width: 6, height: 6).accessibilityLabel("on") }
            }
            .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Color(editor: selected || hovering ? EditorTheme.text : EditorTheme.muted))
                .padding(.horizontal, 16)
                .frame(height: ToolRibbonView.tabStripHeight)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(selected ? Color(editor: EditorTheme.accent) : .clear).frame(height: 2)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }
}

private struct RibbonButton: View {
    let item: RibbonItem
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    private var size: CGSize { ToolRibbonView.buttonSize }
    private var iconID: String { item.id }

    private var title: String {
        switch item {
        case .tool(let tool): Self.shortName(tool)
        case .action(let action): action.title
        }
    }

    private var tooltip: String {
        switch item {
        case .tool(let tool): ToolRibbonView.tooltip(tool, selected: selected)
        case .action(let action): action.tooltip
        }
    }

    private var isNew: Bool { EditorToolRegistry.newToolIDs.contains(item.id) }


    /// Short names that fit under an icon. (The full names stay in tooltips, menus and VoiceOver.)
    static func shortName(_ tool: EditorToolDescriptor) -> String {
        let names = [
            "pointer": "Select", "selectRect": "Area", "selectFreehand": "Lasso", "rectangle": "Rectangle", "roundedRectangle": "Rounded",
            "ellipse": "Ellipse", "line": "Line", "arrow": "Arrow", "doubleArrow": "Double", "pencil": "Pencil", "text": "Text",
            "callout": "Bubble", "ovalCallout": "Oval", "step": "Number", "stepLetter": "Letter", "highlighter": "Highlight", "smartMarker": "Smart Mark",
            "redactBrush": "Redact", "hideText": "Hide Text", "extractText": "Extract", "pickColor": "Pick", "fill": "Fill",
            "blur": "Blur", "pixelate": "Pixelate", "spotlight": "Spotlight", "magnifier": "Magnify", "stamp": "Stamp",
            "measure": "Measure", "autoRedact": "Auto", "adjust": "Adjust", "removeBackground": "Remove BG",
        ]
        return names[tool.id] ?? tool.title
    }

    private var tint: Color { selected ? Color(editor: EditorTheme.accentText) : Color(editor: hovering ? EditorTheme.text : EditorTheme.muted) }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                RibbonIcon(id: iconID, size: 22).frame(height: 22)
                Text(title).font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8).frame(width: size.width - 4)
            }
            .foregroundStyle(tint)
            .frame(width: size.width, height: size.height)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(selected ? Color(editor: EditorTheme.selection) : (hovering ? Color(editor: EditorTheme.chip) : Color.clear)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(selected ? Color(editor: EditorTheme.accent) : Color.clear, lineWidth: 1))
            .overlay(alignment: .topTrailing) {
                if isNew { Circle().fill(Color(editor: EditorTheme.accent)).frame(width: 6, height: 6).padding(7).accessibilityHidden(true) }
            }
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .animation(.easeOut(duration: 0.12), value: selected)
        .overlay(NativeToolTip(text: tooltip).allowsHitTesting(false))
        .accessibilityLabel(tooltip)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct LookButton: View {
    let name: String
    let colors: (RGBAColor, RGBAColor)?
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(colors.map { AnyShapeStyle(LinearGradient(colors: [swiftUIColor($0.0), swiftUIColor($0.1)], startPoint: .topLeading, endPoint: .bottomTrailing)) }
                          ?? AnyShapeStyle(Color(editor: EditorTheme.panelRaised)))
                    .frame(width: 32, height: 22)
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color(editor: EditorTheme.border)))
                Text(name).font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(Color(editor: selected ? EditorTheme.accentText : (hovering ? EditorTheme.text : EditorTheme.muted)))
            .frame(width: ToolRibbonView.buttonSize.width, height: ToolRibbonView.buttonSize.height)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(selected ? Color(editor: EditorTheme.selection) : (hovering ? Color(editor: EditorTheme.chip) : .clear)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(selected ? Color(editor: EditorTheme.accent) : .clear, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Look: \(name)")
        .accessibilityLabel("Look: \(name)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A real AppKit tooltip. SwiftUI's `.help` does not reliably appear for buttons inside this embedded ribbon.
struct NativeToolTip: NSViewRepresentable {
    let text: String
    func makeNSView(context: Context) -> NSView { let view = NSView(); view.toolTip = text; return view }
    func updateNSView(_ view: NSView, context: Context) { view.toolTip = text }
}
