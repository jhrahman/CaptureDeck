import AppKit
import DesignSystem
import EditorEngine
import SwiftUI

@MainActor
final class ToolRibbonModel: ObservableObject {
    @Published var selectedID = ""
    var onSelect: ((EditorToolDescriptor) -> Void)?
}

/// The row of tools along the top of the editor: every tool is a button with its name under the icon, grouped into sections.
/// In a window narrower than the row, it scrolls, with arrows at the ends to reach the rest.
struct ToolRibbonView: View {
    @ObservedObject var model: ToolRibbonModel
    @State private var contentWidth: CGFloat = 0

    static let buttonSize = CGSize(width: 54, height: 58)
    private static let dividerWidth: CGFloat = 17            // the line and the space around it
    static let height: CGFloat = 70

    /// The width the whole row needs: the buttons, the 2 pt gaps inside and between groups, the dividers and the side padding.
    static var rowWidth: CGFloat {
        let groups = EditorToolRegistry.groups.count
        let tools = EditorToolRegistry.groups.reduce(0) { $0 + $1.count }
        let gaps = (tools - groups) + (2 * groups - 2)             // inside the groups, and each side of every divider
        return CGFloat(tools) * buttonSize.width + CGFloat(gaps) * 2 + CGFloat(groups - 1) * dividerWidth + 24 + 4
    }

    /// Short names that fit under an icon. (The full names stay in tooltips, menus and VoiceOver.)
    static func shortName(_ tool: EditorToolDescriptor) -> String {
        let names = [
            "pointer": "Select", "selectRect": "Area", "selectFreehand": "Lasso", "rectangle": "Rectangle", "roundedRectangle": "Rounded",
            "ellipse": "Ellipse", "line": "Line", "arrow": "Arrow", "doubleArrow": "Double", "pencil": "Pencil", "text": "Text",
            "callout": "Bubble", "ovalCallout": "Oval", "step": "Number", "stepLetter": "Letter", "highlighter": "Highlight",
            "redactBrush": "Redact", "hideText": "Hide Text", "extractText": "Extract", "pickColor": "Pick", "fill": "Fill",
            "blur": "Blur", "pixelate": "Pixelate", "spotlight": "Spotlight", "magnifier": "Magnify",
        ]
        return names[tool.id] ?? tool.title
    }

    private static let groupNames = ["Select", "Selection areas", "Shapes", "Lines", "Text and numbers", "Paint, privacy and capture"]

    var body: some View {
        GeometryReader { geometry in
            let overflows = contentWidth > geometry.size.width + 4
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 2) {
                        ForEach(Array(EditorToolRegistry.groups.enumerated()), id: \.offset) { index, group in
                            if index > 0 {
                                Rectangle().fill(Color(editor: EditorTheme.border)).frame(width: 1, height: 34)
                                    .padding(.horizontal, 8).accessibilityHidden(true)
                            }
                            HStack(spacing: 2) {
                                ForEach(group) { tool in
                                    RibbonButton(tool: tool, selected: tool.id == model.selectedID) { model.onSelect?(tool) }
                                }
                            }
                            .id(index)
                            .accessibilityElement(children: .contain)
                            .accessibilityLabel(index < Self.groupNames.count ? Self.groupNames[index] : "Tools")
                        }
                    }
                    .padding(.horizontal, 12)
                    .background(GeometryReader { Color.clear.preference(key: RibbonWidthKey.self, value: $0.size.width) })
                    .frame(minWidth: geometry.size.width)          // centred when the window is wider than the row
                    .frame(height: Self.height)
                }
                .onPreferenceChange(RibbonWidthKey.self) { contentWidth = $0 }
                .overlay(alignment: .leading) {
                    if overflows { arrow("chevron.left", "Show the first tools") { withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(0, anchor: .leading) } } }
                }
                .overlay(alignment: .trailing) {
                    if overflows {
                        arrow("chevron.right", "Show the last tools") {
                            withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(EditorToolRegistry.groups.count - 1, anchor: .trailing) }
                        }
                    }
                }
            }
        }
        .frame(height: Self.height)
        .background(Color(editor: EditorTheme.panel))
        .overlay(alignment: .bottom) { Rectangle().fill(Color(editor: EditorTheme.border)).frame(height: 1) }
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

private struct RibbonButton: View {
    let tool: EditorToolDescriptor
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    private var size: CGSize { ToolRibbonView.buttonSize }

    private var tint: Color {
        selected ? Color(editor: EditorTheme.accentText) : Color(editor: hovering ? EditorTheme.text : EditorTheme.muted)
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                // A live vector symbol (not a pre-rendered bitmap), so every icon stays sharp on any display and scale.
                Image(systemName: NSImage(systemSymbolName: tool.symbol, accessibilityDescription: nil) != nil ? tool.symbol : "questionmark.square")
                    .font(.system(size: 19, weight: .regular))
                    .symbolRenderingMode(.monochrome)
                    .frame(height: 22)
                Text(ToolRibbonView.shortName(tool))
                    .font(.system(size: 10.5, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                    .frame(width: size.width - 4)
            }
            .foregroundStyle(tint)
            .frame(width: size.width, height: size.height)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(selected ? Color(editor: EditorTheme.selection) : (hovering ? Color(editor: EditorTheme.chip) : Color.clear))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(selected ? Color(editor: EditorTheme.accent) : Color.clear, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .animation(.easeOut(duration: 0.12), value: selected)
        .overlay(NativeToolTip(text: "\(tool.title)  (\(tool.key.uppercased()))").allowsHitTesting(false))
        .accessibilityLabel(tool.title)
        .accessibilityHint("Shortcut \(tool.key.uppercased())")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A real AppKit tooltip. SwiftUI's `.help` does not reliably appear for buttons inside this embedded ribbon.
private struct NativeToolTip: NSViewRepresentable {
    let text: String
    func makeNSView(context: Context) -> NSView { let view = NSView(); view.toolTip = text; return view }
    func updateNSView(_ view: NSView, context: Context) { view.toolTip = text }
}
