import AppKit
import CoreModels
import EditorEngine
import DesignSystem
import SwiftUI

/// What the properties bar shows and edits: the look of the selected objects, or of the active drawing tool.
@MainActor
final class ToolOptionsModel: ObservableObject {
    @Published var title = ""
    @Published var properties: [StyleProperty] = []
    @Published var style = AnnotationStyle.default
    /// How many objects are selected (enables the object buttons).
    @Published var selectionCount = 0
    /// Tool-specific names for properties ("Circle" / "Number" for steps).
    @Published var titles: [StyleProperty: String] = [:]
    /// Shown instead of controls when there is nothing to edit yet.
    @Published var hint: String?
    /// True when the controls do not fit on one line, so the bar grows to two.
    @Published var wraps = false
    /// Shown for the area-selection tools: the selected rectangle in pixels (nil = nothing selected).
    @Published var areaSelection: CGRect?
    @Published var isAreaTool = false
    /// The paint bucket's colour: what "Fill" paints a selected area with.
    @Published var areaFillColor = RGBAColor.black
    /// Pick Color: whether that tool is active, and the last colour it picked.
    @Published var isPickTool = false
    @Published var picked: RGBAColor?
    /// Whether the main colour box offers "Transparent" (paint bucket fills).
    @Published var offersTransparent = false
    var onAreaFillColor: ((RGBAColor) -> Void)?
    /// Pick Color: a recent colour was clicked.
    var onRecentColor: ((RGBAColor) -> Void)?
    /// Extract Text: whether that tool is active, and whether it has found text to copy.
    @Published var isTextTool = false
    @Published var hasRecognizedText = false
    /// A status line and an extra button supplied by the active tool (Hide Text: how many words were found, and Hide All).
    @Published var toolStatus: String?
    @Published var toolButton: (title: String, symbol: String)?
    /// One line on what the active tool does, shown beside its name while nothing is selected.
    @Published var toolHint = ""
    /// Measure: the unit distances are shown in, and whether the scale has been calibrated.
    @Published var isMeasureTool = false
    @Published var measureUnit = MeasureUnit.px
    @Published var measureIsCalibrated = false
    @Published var isCalibrating = false
    var onMeasureUnit: ((MeasureUnit) -> Void)?
    var onSetScale: (() -> Void)?

    /// Called whenever the user changes something in the bar.
    var onStyleEdited: ((AnnotationStyle) -> Void)?
    var onAction: ((ObjectAction) -> Void)?

    enum ObjectAction { case savePDF, copyAllText, showText, copyAreaText, copyHex, copyRGB, fillWithPicked, pickFromScreen, duplicate, delete, bringToFront, sendToBack, crop, copyArea, deselectArea, selectAllArea, toolButton, eraseArea, fillArea }

    func title(_ property: StyleProperty, default fallback: String) -> String { titles[property] ?? fallback }

    func edit(_ change: (inout AnnotationStyle) -> Void) {
        var new = style
        change(&new)
        guard new != style else { return }
        style = new
        onStyleEdited?(new)
    }
}

/// SwiftUI also has a `TextAlignment`; this one is ours.
private typealias Align = EditorEngine.TextAlignment

/// A colour written the ways people paste it.
enum ColorText {
    static func hex(_ color: RGBAColor) -> String { String(color.hex.prefix(7)).uppercased() }
    static func rgb(_ color: RGBAColor) -> String {
        "RGB(\([color.red, color.green, color.blue].map { String(Int(($0 * 255).rounded())) }.joined(separator: ", ")))"
    }
}

func swiftUIColor(_ c: RGBAColor) -> Color { Color(.sRGB, red: c.red, green: c.green, blue: c.blue, opacity: c.alpha) }

func rgba(_ color: Color) -> RGBAColor {
    let ns = NSColor(color).usingColorSpace(.sRGB) ?? .black
    return RGBAColor(red: ns.redComponent, green: ns.greenComponent, blue: ns.blueComponent, alpha: ns.alphaComponent)
}

/// The contextual tool settings strip above the canvas.
struct ToolOptionsView: View {
    @ObservedObject var model: ToolOptionsModel

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            controlsBody
                // May be narrower than one long line of controls: the bar then still measures the window's width (not the
                // overflowing line's), and so knows to wrap.
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .center)
                .background(widthProbe(ideal: true))
        }
        .padding(.horizontal, 12)
        .frame(maxHeight: .infinity, alignment: .top)
        .tint(Color(editor: EditorTheme.accent))
        .background(Color(editor: EditorTheme.panelRaised))
        .overlay(alignment: .bottom) { Rectangle().fill(Color(editor: EditorTheme.border)).frame(height: 1) }
        .onPreferenceChange(IdealWidthKey.self) { ideal in
            // Re-measured whenever the controls change; one line is preferred.
            if let ideal { measuredIdeal = ideal; recompute() }
        }
        .background(GeometryReader { proxy in Color.clear.onAppear { available = proxy.size.width; recompute() }
            .onChange(of: proxy.size.width) { available = $0; recompute() } })
    }

    @State private var measuredIdeal: CGFloat = 0
    @State private var available: CGFloat = 10_000

    private func recompute() {
        let reserved: CGFloat = 24
        let wraps = measuredIdeal + reserved > available
        if wraps != model.wraps { model.wraps = wraps }
    }

    /// Reports how wide all the controls would be on a single line.
    private func widthProbe(ideal: Bool) -> some View {
        controlsRow.fixedSize().hidden().background(GeometryReader { proxy in
            Color.clear.preference(key: IdealWidthKey.self, value: proxy.size.width)
        })
    }

    private var controlsRow: some View {
        HStack(spacing: 10) {
            Text(model.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(editor: EditorTheme.text)).lineLimit(1).fixedSize()
            if !model.toolHint.isEmpty, model.selectionCount == 0 {
                Text("·  \(model.toolHint)").font(.system(size: 13)).foregroundStyle(Color(editor: EditorTheme.muted)).lineLimit(1).fixedSize()
            }
            ForEach(model.properties, id: \.self) { control(for: $0) }
            toolExtras
        }
    }

    /// What the active tool adds to the bar: a status line and a button (Hide Text).
    @ViewBuilder private var toolExtras: some View {
        if model.isMeasureTool { measureControls }
        if let button = model.toolButton { actionButton(button.symbol, button.title) { model.onAction?(.toolButton) } }
        if let status = model.toolStatus { Text(status).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
    }

    /// Measure: the unit, and the way to calibrate against something of known size.
    private var measureControls: some View {
        HStack(spacing: 6) {
            Divider().frame(height: 16)
            ForEach(MeasureUnit.allCases, id: \.self) { unit in
                ChipButton(title: unit.title, selected: model.measureUnit == unit) { model.onMeasureUnit?(unit) }
                    .help(unit == .px ? "Pixels of the picture"
                          : (model.measureIsCalibrated ? "Show distances in \(unit.longName.lowercased())"
                             : "Show distances in \(unit.longName.lowercased()), estimated from the screen. Use Set scale for an exact reading."))
            }
            Button { model.onSetScale?() } label: {
                Label(model.isCalibrating ? "Now drag over something of known size" : "Set scale…", systemImage: "ruler").font(.system(size: 12))
            }
            .buttonStyle(.bordered).controlSize(.small)
            .help("Draw over something whose real size you know (a ruler, a 100 mm card), then say how long it is.")
        }
    }

    /// Pick Color: what was picked, its values to copy, and what to do with it next.
    private var pickBar: some View {
        HStack(spacing: 10) {
            Text(model.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(editor: EditorTheme.text))
            if let color = model.picked {
                RoundedRectangle(cornerRadius: 5).fill(swiftUIColor(color)).frame(width: 34, height: 22)
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.primary.opacity(0.35), lineWidth: 1))
                Text("\(ColorText.hex(color))   \(ColorText.rgb(color))")
                    .font(.system(size: 12, weight: .medium)).monospacedDigit().textSelection(.enabled).fixedSize()
                actionButton("doc.on.doc", "Copy HEX") { model.onAction?(.copyHex) }
                actionButton("doc.on.doc", "Copy RGB") { model.onAction?(.copyRGB) }
                actionButton("paintbrush.fill", "Fill with this color") { model.onAction?(.fillWithPicked) }
            } else {
                Text("Click any pixel of the picture to see its color.").font(.caption).foregroundStyle(.secondary)
            }
            actionButton("eyedropper", "Pick from screen") { model.onAction?(.pickFromScreen) }
            recentChips
        }
    }

    /// Colours picked or chosen lately: click one to bring it back into the bar (to copy it or fill with it).
    @ViewBuilder private var recentChips: some View {
        let recent = RecentColors.all.prefix(6)
        if !recent.isEmpty {
            Divider().frame(height: 16)
            ForEach(Array(recent.enumerated()), id: \.offset) { _, swatch in
                Button { model.onRecentColor?(swatch) } label: {
                    Circle().fill(swiftUIColor(swatch)).frame(width: 16, height: 16)
                        .overlay(Circle().stroke(Color.primary.opacity(0.3), lineWidth: 1))
                }
                .buttonStyle(.plain).help("\(ColorText.hex(swatch)) · click to use it").accessibilityLabel(ColorText.hex(swatch))
            }
        }
    }

    /// Extract Text: what to do next, and buttons for the whole picture's text.
    private var textBar: some View {
        HStack(spacing: 10) {
            Text(model.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(editor: EditorTheme.text)).lineLimit(1).fixedSize()
            actionButton("doc.on.doc", "Copy All Text") { model.onAction?(.copyAllText) }.disabled(!model.hasRecognizedText)
            actionButton("text.alignleft", "View & Edit…") { model.onAction?(.showText) }.disabled(!model.hasRecognizedText)
            actionButton("doc.richtext", "Save PDF…") { model.onAction?(.savePDF) }
            if let status = model.toolStatus { Text(status).font(.caption).foregroundStyle(.secondary).lineLimit(1).fixedSize() }
        }
    }

    private var areaBar: some View {
        HStack(spacing: 10) {
            Text(model.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(editor: EditorTheme.text))
            if let r = model.areaSelection {
                Text("\(Int(r.width)) × \(Int(r.height)) px  at  \(Int(r.minX)), \(Int(r.minY))")
                    .font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
                actionButton("crop", "Crop") { model.onAction?(.crop) }
                actionButton("doc.on.doc", "Copy") { model.onAction?(.copyArea) }
                actionButton("doc.text.viewfinder", "Copy Text") { model.onAction?(.copyAreaText) }
                actionButton("trash", "Delete") { model.onAction?(.eraseArea) }
                actionButton("paintbrush.fill", "Fill") { model.onAction?(.fillArea) }
                ColorSwatchButton(color: Binding(get: { model.areaFillColor }, set: { model.onAreaFillColor?($0) }),
                                  allowsClear: true, help: "Color that Fill paints with. Choosing one fills the area.", clearTitle: "Transparent",
                                  onChosen: { model.onAction?(.fillArea) })
                actionButton("xmark.circle", "Deselect") { model.onAction?(.deselectArea) }
            } else {
                Text("Drag on the picture to choose an area, then crop, copy, delete or fill it.").font(.caption).foregroundStyle(.secondary)
            }
            actionButton("rectangle.dashed", "Select All") { model.onAction?(.selectAllArea) }
        }
    }

    private func actionButton(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: symbol).font(.system(size: 12)) }
            .buttonStyle(.bordered).controlSize(.small)
    }

    @ViewBuilder private var controlsBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.isTextTool && model.properties.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) { textBar }.frame(height: 48)
            } else if model.isPickTool && model.properties.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) { pickBar }.frame(height: 48)
            } else if let hint = model.hint, model.properties.isEmpty {
                HStack(spacing: 10) {
                    Text(model.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(editor: EditorTheme.text))
                    Text(hint).font(.caption).foregroundStyle(.secondary)
                }
                .frame(height: 48)
            } else if model.isAreaTool {
                // Scrolls sideways in a window too narrow for all the buttons, so none is ever squeezed or cut off.
                ScrollView(.horizontal, showsIndicators: false) { areaBar.fixedSize() }.frame(height: 48)
            } else if model.wraps {
                WrapLayout(spacing: 10, rowSpacing: 4) {
                    Text(model.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(editor: EditorTheme.text))
                    ForEach(model.properties, id: \.self) { control(for: $0) }
                    toolExtras
                }
                .padding(.vertical, 6)
            } else {
                controlsRow.frame(height: 48)
            }
        }
    }

    private func iconButton(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 24, height: 22) }
            .buttonStyle(.borderless).help(help).accessibilityLabel(help)
    }

    @ViewBuilder private func control(for property: StyleProperty) -> some View {
        switch property {
        case .stroke:
            labelled(model.title(.stroke, default: "Color")) {
                QuickColors(color: Binding(get: { model.style.strokeColor }, set: { c in model.edit { $0.strokeColor = c } }))
                ColorSwatchButton(color: Binding(get: { model.style.strokeColor }, set: { c in model.edit { $0.strokeColor = c } }),
                                  allowsClear: model.offersTransparent, help: model.title(.stroke, default: "Color"), clearTitle: "Transparent")
            }
        case .fill:
            labelled(model.title(.fill, default: "Fill")) {
                ColorSwatchButton(color: Binding(get: { model.style.fillColor }, set: { c in model.edit { $0.fillColor = c } }),
                                  allowsClear: true, help: "Fill color")
            }
        case .width:
            labelled(model.title(.width, default: "Width")) {
                if model.title(.width, default: "Width") == "Width" {
                    WidthPresets(width: Binding(get: { model.style.lineWidth }, set: { v in model.edit { $0.lineWidth = v } }))
                }
                Slider(value: Binding(get: { model.style.lineWidth }, set: { v in model.edit { $0.lineWidth = v.rounded() } }), in: 1...40)
                    .frame(width: 64)
                    .accessibilityLabel(model.title(.width, default: "Width"))
                Text("\(Int(model.style.lineWidth))").monospacedDigit().frame(width: 22, alignment: .trailing).font(.caption)
            }
        case .opacity:
            labelled("Opacity") {
                Slider(value: Binding(get: { model.style.opacity }, set: { v in model.edit { $0.opacity = v } }), in: 0.05...1)
                    .frame(width: 56)
                    .accessibilityLabel("Opacity")
                Text("\(Int((model.style.opacity * 100).rounded()))%").monospacedDigit().frame(width: 32, alignment: .trailing).font(.caption)
            }
        case .dash:
            labelled("Line") {
                Picker("Line", selection: Binding(get: { model.style.dash }, set: { v in model.edit { $0.dash = v } })) {
                    Text("Solid").tag(DashStyle.solid)
                    Text("Dashed").tag(DashStyle.dashed)
                    Text("Dotted").tag(DashStyle.dotted)
                }
                .labelsHidden().frame(width: 84)
            }
        case .fontName:
            labelled("Font") {
                let fonts = TextFonts.menu(including: model.style.fontName)
                Picker("Font", selection: Binding(get: { model.style.fontName }, set: { v in model.edit { $0.fontName = v } })) {
                    ForEach(fonts.pinned, id: \.self) { Text($0).tag($0) }
                    Divider()
                    ForEach(fonts.others, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden().frame(width: 112)
            }
        case .fontSize:
            labelled(model.title(.fontSize, default: "Size")) {
                Slider(value: Binding(get: { model.style.fontSize }, set: { v in model.edit { $0.fontSize = v.rounded() } }), in: 8...200)
                    .frame(width: 64)
                    .accessibilityLabel(model.title(.fontSize, default: "Size"))
                Text("\(Int(model.style.fontSize))").monospacedDigit().frame(width: 22, alignment: .trailing).font(.caption)
            }
        case .bold:
            Toggle(isOn: Binding(get: { model.style.bold }, set: { v in model.edit { $0.bold = v } })) { Image(systemName: "bold") }
                .toggleStyle(.button).help("Bold").accessibilityLabel("Bold")
        case .italic:
            Toggle(isOn: Binding(get: { model.style.italic }, set: { v in model.edit { $0.italic = v } })) { Image(systemName: "italic") }
                .toggleStyle(.button).help("Italic").accessibilityLabel("Italic")
        case .underline:
            Toggle(isOn: Binding(get: { model.style.underline }, set: { v in model.edit { $0.underline = v } })) { Image(systemName: "underline") }
                .toggleStyle(.button).help("Underline").accessibilityLabel("Underline")
        case .strikethrough:
            Toggle(isOn: Binding(get: { model.style.strikethrough }, set: { v in model.edit { $0.strikethrough = v } })) { Image(systemName: "strikethrough") }
                .toggleStyle(.button).help("Strikethrough").accessibilityLabel("Strikethrough")
        case .textOutline:
            labelled("Outline") {
                ColorSwatchButton(color: Binding(get: { model.style.textOutlineColor }, set: { c in model.edit { $0.textOutlineColor = c } }),
                                  allowsClear: false, help: "Letter outline color")
                Slider(value: Binding(get: { model.style.textOutlineWidth }, set: { v in model.edit { $0.textOutlineWidth = v.rounded() } }), in: 0...12, step: 1)
                    .frame(width: 52).accessibilityLabel("Letter outline width")
                Text("\(Int(model.style.textOutlineWidth))").monospacedDigit().frame(width: 18, alignment: .trailing).font(.caption)
            }
        case .textShadow:
            Toggle(isOn: Binding(get: { model.style.textShadow }, set: { v in model.edit { $0.textShadow = v } })) { Image(systemName: "shadow") }
                .toggleStyle(.button).help("Shadow behind the letters").accessibilityLabel("Shadow")
        case .lineSpacing:
            labelled("Lines") {
                Slider(value: Binding(get: { model.style.lineSpacing }, set: { v in model.edit { $0.lineSpacing = v.rounded() } }), in: -10...60)
                    .frame(width: 52).accessibilityLabel("Space between lines")
            }
        case .letterSpacing:
            labelled("Letters") {
                Slider(value: Binding(get: { model.style.letterSpacing }, set: { v in model.edit { $0.letterSpacing = v.rounded() } }), in: -5...30)
                    .frame(width: 52).accessibilityLabel("Space between letters")
            }
        case .alignment:
            Picker("Alignment", selection: Binding(get: { model.style.alignment }, set: { v in model.edit { $0.alignment = v } })) {
                Image(systemName: "text.alignleft").tag(Align.left).accessibilityLabel("Align left")
                Image(systemName: "text.aligncenter").tag(Align.center).accessibilityLabel("Align center")
                Image(systemName: "text.alignright").tag(Align.right).accessibilityLabel("Align right")
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 96)
        case .strength:
            labelled(model.title(.strength, default: "Strength")) {
                Slider(value: Binding(get: { model.style.strength }, set: { v in model.edit { $0.strength = v.rounded() } }), in: 1...60)
                    .frame(width: 80)
                    .accessibilityLabel(model.title(.strength, default: "Strength"))
                Text("\(Int(model.style.strength))").monospacedDigit().frame(width: 24, alignment: .trailing).font(.caption)
            }
            .help(model.offersTransparent ? "How different a neighboring color may be and still get filled. Higher fills more." : "")
        case .redaction:
            labelled(model.title(.redaction, default: "Hide with")) {
                Picker("Hide with", selection: Binding(get: { model.style.redaction }, set: { v in model.edit { $0.redaction = v } })) {
                    ForEach(RedactionMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 220)
            }
        case .endHead:
            labelled(model.title(.endHead, default: "Head")) { headPicker(model.style.endHead, atStart: false) { v in model.edit { $0.endHead = v } } }
        case .startHead:
            labelled(model.title(.startHead, default: "Tail")) { headPicker(model.style.startHead, atStart: true) { v in model.edit { $0.startHead = v } } }
        case .textColor:
            labelled(model.title(.textColor, default: "Text")) {
                ColorSwatchButton(color: Binding(get: { model.style.textColor }, set: { c in model.edit { $0.textColor = c } }),
                                  allowsClear: false, help: "Text color")
            }
        case .zoom:
            labelled(model.title(.zoom, default: "Zoom")) {
                Slider(value: Binding(get: { model.style.strength }, set: { v in model.edit { $0.strength = v.rounded() } }), in: 2...8, step: 1)
                    .frame(width: 64)
                    .accessibilityLabel(model.title(.zoom, default: "Zoom"))
                Text("\(Int(model.style.strength))×").monospacedDigit().frame(width: 26, alignment: .trailing).font(.caption)
            }
        case .sketchy:
            Toggle(isOn: Binding(get: { model.style.sketchy }, set: { v in model.edit { $0.sketchy = v } })) { Image(systemName: "scribble") }
                .toggleStyle(.button).help("Hand-drawn look").accessibilityLabel("Hand-drawn")
        case .halo:
            labelled("Outline") {
                ColorSwatchButton(color: Binding(get: { model.style.outlineColor }, set: { c in model.edit { $0.outlineColor = c } }),
                                  allowsClear: false, help: "Outline color")
                Slider(value: Binding(get: { model.style.outlineWidth }, set: { v in model.edit { $0.outlineWidth = v.rounded() } }), in: 0...12, step: 1)
                    .frame(width: 52).accessibilityLabel("Outline width")
                Text("\(Int(model.style.outlineWidth))").monospacedDigit().frame(width: 18, alignment: .trailing).font(.caption)
            }
        case .cornerRadius:
            labelled("Corners") {
                Slider(value: Binding(get: { model.style.cornerRadius }, set: { v in model.edit { $0.cornerRadius = v.rounded() } }), in: 0...100)
                    .frame(width: 56)
                    .accessibilityLabel("Corners")
            }
        }
    }

    private func headPicker(_ current: ArrowHeadStyle, atStart: Bool, _ set: @escaping (ArrowHeadStyle) -> Void) -> some View {
        HeadPickerButton(current: current, atStart: atStart, color: model.style.strokeColor, set: set)
    }

    private func labelled<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 5) {
            // Never squeezed: SwiftUI could shrink a name to a few points ("Hid / e / w…") even with room to spare. A bar
            // that really is too narrow moves to two lines instead.
            Text(title).font(.caption).foregroundStyle(.secondary).lineLimit(1).fixedSize()
            content()
        }
    }
}

/// Six ready colours one click away, next to the full colour button. Keeps a half-transparent colour's transparency.
struct QuickColors: View {
    @Binding var color: RGBAColor

    private static let colors: [(name: String, hex: String)] = [
        ("Red", "#E5383B"), ("Amber", "#FFB020"), ("Green", "#2FBF71"), ("Teal", "#1D87A9"), ("White", "#FFFFFF"), ("Ink", "#14181C"),
    ]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Self.colors, id: \.hex) { entry in
                if let swatch = RGBAColor(hex: entry.hex) {
                    let current = isCurrent(swatch)
                    Button { choose(swatch) } label: {
                        Circle().fill(swiftUIColor(swatch)).frame(width: 18, height: 18)
                            .overlay(Circle().stroke(Color(editor: EditorTheme.border), lineWidth: 1))
                            .padding(3)
                            .overlay(Circle().stroke(Color(editor: EditorTheme.accentText), lineWidth: current ? 2 : 0))
                            .frame(width: 28, height: 28).contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(entry.name).accessibilityLabel(entry.name)
                    .accessibilityAddTraits(current ? .isSelected : [])
                }
            }
        }
    }

    private func isCurrent(_ swatch: RGBAColor) -> Bool {
        abs(color.red - swatch.red) < 0.01 && abs(color.green - swatch.green) < 0.01 && abs(color.blue - swatch.blue) < 0.01 && color.alpha > 0
    }

    private func choose(_ swatch: RGBAColor) {
        var new = swatch
        if color.alpha > 0 && color.alpha < 1 { new.alpha = color.alpha }
        color = new
        RecentColors.add(new)
    }
}

/// Thin, medium and thick in one click; the slider next to it is for anything in between.
struct WidthPresets: View {
    @Binding var width: Double

    private static let presets: [(name: String, width: Double, height: CGFloat)] = [("Thin", 2, 2), ("Medium", 5, 4), ("Thick", 10, 7)]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Self.presets, id: \.name) { preset in
                let current = abs(width - preset.width) < 0.5
                Button { width = preset.width } label: {
                    RoundedRectangle(cornerRadius: 2).fill(current ? Color(editor: EditorTheme.accentText) : Color(editor: EditorTheme.muted))
                        .frame(width: 16, height: preset.height)
                        .frame(width: 30, height: 26)
                        .background(RoundedRectangle(cornerRadius: 8).fill(current ? Color(editor: EditorTheme.selection) : Color(editor: EditorTheme.chip).opacity(0.6)))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(current ? Color(editor: EditorTheme.accent) : .clear, lineWidth: 1))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("\(preset.name) line").accessibilityLabel("\(preset.name) line")
                .accessibilityAddTraits(current ? .isSelected : [])
            }
        }
    }
}

private struct IdealWidthKey: PreferenceKey {
    static let defaultValue: CGFloat? = nil
    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) { value = nextValue() ?? value }
}

/// Lays children left to right and wraps to a new row when the line is full.
struct WrapLayout: Layout {
    var spacing: CGFloat = 8
    var rowSpacing: CGFloat = 6

    private func rows(_ subviews: Subviews, width: CGFloat) -> (frames: [CGRect], size: CGSize) {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += rowHeight + rowSpacing; rowHeight = 0 }
            frames.append(CGRect(x: x, y: y, width: size.width, height: size.height))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            maxX = max(maxX, x - spacing)
        }
        return (frames, CGSize(width: maxX, height: y + rowHeight))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        rows(subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let laid = rows(subviews, width: bounds.width)
        // Centre each item vertically within its row.
        var rowTops: [CGFloat: CGFloat] = [:]
        for f in laid.frames { rowTops[f.minY] = max(rowTops[f.minY] ?? 0, f.height) }
        for (view, frame) in zip(subviews, laid.frames) {
            let rowHeight = rowTops[frame.minY] ?? frame.height
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY + (rowHeight - frame.height) / 2),
                       proposal: ProposedViewSize(frame.size))
        }
    }
}
