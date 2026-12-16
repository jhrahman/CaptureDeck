import AppKit
import CoreModels
import DesignSystem
import EditorEngine
import Settings
import SwiftUI
import UniformTypeIdentifiers

/// What the inspector on the right of the picture is showing.
@MainActor
final class InspectorState: ObservableObject {
    @Published var panel: InspectorPanel?
    let adjust: AdjustModel
    let beautify: BeautifyModel
    let stamps: StampModel
    let autoRedact: AutoRedactModel
    let removeBackground: RemoveBackgroundModel

    init(document: EditorDocument, settings: SettingsStore? = nil) {
        adjust = AdjustModel(document: document)
        beautify = BeautifyModel(document: document)
        if settings == nil {
            // No settings means a test or a preview: keep it away from the real preferences and the user's stamp folder.
            let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("stamps-\(UUID().uuidString)", isDirectory: true)
            stamps = StampModel(store: CustomStampStore(directory: scratch), settings: nil, defaults: UserDefaults(suiteName: "scratch-\(UUID().uuidString)") ?? .standard)
        } else {
            stamps = StampModel(settings: settings)
        }
        autoRedact = AutoRedactModel(document: document)
        removeBackground = RemoveBackgroundModel(document: document)
    }
}

/// The panel on the right: 300 points wide, for the tools that need more than the options bar.
struct InspectorView: View {
    @ObservedObject var state: InspectorState

    static let width: CGFloat = 300

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                switch state.panel {
                case .adjust?: AdjustPanel(model: state.adjust)
                case .beautify?: BeautifyPanel(model: state.beautify)
                case .autoRedact?: AutoRedactPanel(model: state.autoRedact)
                case .stamps?: StampPanel(model: state.stamps)
                case .removeBackground?: RemoveBackgroundPanel(model: state.removeBackground)
                case nil: EmptyView()
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: Self.width)
        .background(Color(editor: EditorTheme.panel))
        .overlay(alignment: .leading) { Rectangle().fill(Color(editor: EditorTheme.border)).frame(width: 1) }
        .tint(Color(editor: EditorTheme.accent))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Inspector")
    }
}

// MARK: - Shared pieces

private struct PanelHeader: View {
    let title: String
    let detail: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(Color(editor: EditorTheme.text)).accessibilityAddTraits(.isHeader)
            Text(detail).font(.system(size: 13)).foregroundStyle(Color(editor: EditorTheme.muted)).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased()).font(.system(size: 11, weight: .semibold)).tracking(0.6)
            .foregroundStyle(Color(editor: EditorTheme.muted)).accessibilityAddTraits(.isHeader)
    }
}

/// A small pill button; `selected` shows the accent ring.
struct ChipButton: View {
    let title: String
    var selected = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                .foregroundStyle(Color(editor: selected ? EditorTheme.accentText : (hovering ? EditorTheme.text : EditorTheme.muted)))
                .padding(.horizontal, 12).frame(height: 30)
                .background(Capsule().fill(selected ? Color(editor: EditorTheme.selection) : Color(editor: hovering ? EditorTheme.chip : EditorTheme.panelRaised)))
                .overlay(Capsule().strokeBorder(Color(editor: selected ? EditorTheme.accent : EditorTheme.border)))
        }
        .buttonStyle(PressStyle()).onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }
}

private struct SliderRow: View {
    let title: String
    let value: Int
    let range: ClosedRange<Int>
    var unit = ""
    let onEdit: (Int) -> Void
    let onCommit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.system(size: 14)).foregroundStyle(Color(editor: EditorTheme.text))
                Spacer()
                Text("\(value)\(unit)").font(.system(size: 13)).monospacedDigit().foregroundStyle(Color(editor: EditorTheme.muted))
            }
            Slider(value: Binding(get: { Double(value) }, set: { onEdit(Int($0.rounded())) }), in: Double(range.lowerBound)...Double(range.upperBound),
                   onEditingChanged: { editing in if !editing { onCommit() } })
                .accessibilityLabel(title).accessibilityValue("\(value)\(unit)")
        }
    }
}

private struct SwitchRow: View {
    let title: String
    let isOn: Bool
    let action: () -> Void
    var body: some View {
        HStack {
            Text(title).font(.system(size: 14)).foregroundStyle(Color(editor: EditorTheme.text))
            Spacer()
            Toggle("", isOn: Binding(get: { isOn }, set: { _ in action() })).toggleStyle(.switch).labelsHidden().accessibilityLabel(title)
        }
    }
}

/// Gives every button a pressed state (a slight dip), so a click is felt as well as seen.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.82 : 1).scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

struct PrimaryButton: View {
    let title: String
    var enabled = true
    var height: CGFloat = 40
    let action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                .frame(maxWidth: .infinity).frame(height: height)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(hovering && enabled ? Color(red: 0.106, green: 0.498, blue: 0.624) : Color(nsColor: EditorTheme.primary)).opacity(enabled ? 1 : 0.4))
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(PressStyle()).disabled(!enabled).onHover { hovering = $0 }
    }
}

struct SecondaryButton: View {
    let title: String
    var icon: String?
    let action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let icon { RibbonIcon(id: icon, size: 16) }
                Text(title).font(.system(size: 13, weight: .medium))
            }
            .foregroundStyle(Color(editor: EditorTheme.text))
            .frame(maxWidth: .infinity).frame(height: 36)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(editor: hovering ? EditorTheme.chip : EditorTheme.panelRaised)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color(editor: EditorTheme.border)))
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(PressStyle()).onHover { hovering = $0 }
    }
}

/// A swatch gradient drawn along the same CSS-style angle the export uses (0° up, 90° right), so swatches preview the current angle.
private func gradientFill(_ from: RGBAColor, _ to: RGBAColor, angle: Double = 135) -> LinearGradient {
    let r = angle * .pi / 180
    let dx = sin(r) / 2, dy = -cos(r) / 2
    return LinearGradient(colors: [swiftUIColor(from), swiftUIColor(to)],
                          startPoint: UnitPoint(x: 0.5 - dx, y: 0.5 - dy), endPoint: UnitPoint(x: 0.5 + dx, y: 0.5 + dy))
}

private struct SwatchButton<Fill: ShapeStyle>: View {
    let name: String
    let fill: Fill
    let selected: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(fill).frame(width: 34, height: 34)
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color(editor: EditorTheme.border)))
                .padding(2)
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(selected ? Color(editor: EditorTheme.accentText) : .clear, lineWidth: 2))
        }
        .buttonStyle(.plain).help(name).accessibilityLabel(name)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }
}

/// The Picture background: an upload placeholder (click or drop an image), or the chosen picture with Replace and Remove.
private struct PictureDropZone: View {
    @ObservedObject var model: BeautifyModel
    @State private var targeted = false

    var body: some View {
        if let data = model.pictureData, let image = NSImage(data: data) {
            VStack(alignment: .leading, spacing: 10) {
                Image(nsImage: image).resizable().scaledToFill().frame(height: 110).frame(maxWidth: .infinity).clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color(editor: EditorTheme.border)))
                HStack(spacing: 8) {
                    SecondaryButton(title: "Replace", icon: "arrow.triangle.2.circlepath") { model.onChoosePicture?() }
                    SecondaryButton(title: "Remove", icon: "trash") { model.removePicture() }
                }
            }
            .onDrop(of: [.fileURL], isTargeted: $targeted, perform: drop)
        } else {
            Button { model.onChoosePicture?() } label: {
                VStack(spacing: 8) {
                    Image(systemName: "photo.badge.arrow.down").font(.system(size: 26, weight: .light))
                    Text("Upload a picture").font(.system(size: 14, weight: .semibold))
                    Text("Click to browse, or drop an image here").font(.system(size: 12)).foregroundStyle(Color(editor: EditorTheme.muted))
                    Text("PNG, JPEG, HEIC").font(.system(size: 11)).foregroundStyle(Color(editor: EditorTheme.muted).opacity(0.7))
                }
                .foregroundStyle(Color(editor: targeted ? EditorTheme.accentText : EditorTheme.text))
                .frame(maxWidth: .infinity).frame(height: 140)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(editor: targeted ? EditorTheme.selection : EditorTheme.panelRaised)))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color(editor: targeted ? EditorTheme.accent : EditorTheme.border), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .onDrop(of: [.fileURL], isTargeted: $targeted, perform: drop)
            .accessibilityLabel("Upload a picture for the background")
        }
    }

    private func drop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else { return false }
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            guard let url, UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true else { return }
            DispatchQueue.main.async { model.onPictureURL?(url) }
        }
        return true
    }
}

// MARK: - Adjust

struct AdjustPanel: View {
    @ObservedObject var model: AdjustModel

    var body: some View {
        PanelHeader(title: "Adjust", detail: "Changes the whole picture. Kept editable until you save.")
        FlowRow {
            ForEach(ImageAdjustments.presets) { preset in
                ChipButton(title: preset.name, selected: model.activePreset == preset.name) { model.apply(preset) }
            }
        }
        SliderRow(title: "Brightness", value: model.values.brightness, range: -100...100, onEdit: { v in model.edit { $0.brightness = v } }, onCommit: model.commit)
        SliderRow(title: "Contrast", value: model.values.contrast, range: -100...100, onEdit: { v in model.edit { $0.contrast = v } }, onCommit: model.commit)
        SliderRow(title: "Saturation", value: model.values.saturation, range: -100...100, onEdit: { v in model.edit { $0.saturation = v } }, onCommit: model.commit)
        SliderRow(title: "Sharpness", value: model.values.sharpness, range: 0...100, onEdit: { v in model.edit { $0.sharpness = v } }, onCommit: model.commit)
        SwitchRow(title: "Invert colors", isOn: model.values.invert, action: model.toggleInvert)
        HStack(spacing: 8) {
            SecondaryButton(title: model.comparing ? "Showing original" : "Compare with original") { model.comparing.toggle() }
            SecondaryButton(title: "Reset", action: model.reset).disabled(model.values.isIdentity)
        }
    }
}

// MARK: - Beautify

struct BeautifyPanel: View {
    @ObservedObject var model: BeautifyModel
    @State private var fineTune = false

    private func isSelected(_ background: BeautifyBackground) -> Bool { model.style.background == background }

    private var gradientColors: (from: RGBAColor, to: RGBAColor)? {
        if case .gradient(let from, let to) = model.style.background { return (from, to) }
        return nil
    }

    /// Two colour wells with a swap button, a live preview strip, and the angle.
    @ViewBuilder private var gradientEditor: some View {
        if let colors = gradientColors {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    colorWell("From", colors.from) { c in model.editSettling { if case .gradient(_, let to) = $0.background { $0.background = .gradient(from: c, to: to) } } }
                    Button {
                        model.edit { if case .gradient(let f, let t) = $0.background { $0.background = .gradient(from: t, to: f) } }; model.commit()
                    } label: { Image(systemName: "arrow.left.arrow.right").font(.system(size: 12, weight: .semibold)) }
                        .buttonStyle(.bordered).controlSize(.small).help("Swap the two colors").accessibilityLabel("Swap colors")
                    colorWell("To", colors.to) { c in model.editSettling { if case .gradient(let from, _) = $0.background { $0.background = .gradient(from: from, to: c) } } }
                }
                SliderRow(title: "Angle", value: Int(model.style.angle), range: 0...360, unit: "°",
                          onEdit: { v in model.edit { $0.angle = Double(v) } }, onCommit: model.commit)
                FlowRow(spacing: 6) {
                    ForEach([(0, "arrow.up"), (45, "arrow.up.right"), (90, "arrow.right"), (135, "arrow.down.right"),
                             (180, "arrow.down"), (225, "arrow.down.left"), (270, "arrow.left"), (315, "arrow.up.left")], id: \.0) { angle, symbol in
                        Button { model.edit { $0.angle = Double(angle) }; model.commit() } label: {
                            Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color(editor: Int(model.style.angle) == angle ? EditorTheme.accentText : EditorTheme.muted))
                                .frame(width: 30, height: 28)
                                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color(editor: Int(model.style.angle) == angle ? EditorTheme.selection : EditorTheme.panelRaised)))
                        }.buttonStyle(.plain).help("\(angle)°").accessibilityLabel("Angle \(angle) degrees")
                    }
                }
            }
        }
    }

    @ViewBuilder private var colorEditor: some View {
        if case .solid(let color) = model.style.background {
            HStack(spacing: 10) {
                colorWell("Custom", color) { c in model.editSettling { $0.background = .solid(c) } }
                Text(color.hex.prefix(7)).font(.system(size: 12, design: .monospaced)).foregroundStyle(Color(editor: EditorTheme.muted))
                Spacer()
            }
        }
    }

    private func colorWell(_ title: String, _ color: RGBAColor, _ set: @escaping (RGBAColor) -> Void) -> some View {
        HStack(spacing: 6) {
            ColorPicker("", selection: Binding(get: { swiftUIColor(color) }, set: { set(rgba($0)) }), supportsOpacity: false).labelsHidden()
            Text(title).font(.system(size: 12)).foregroundStyle(Color(editor: EditorTheme.muted))
        }
    }

    var body: some View {
        PanelHeader(title: "Beautify", detail: "Make it ready to share. It is added when you copy or save; your original stays untouched.")

        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Best for")
            ForEach(BeautifyUseCase.all) { useCase in
                UseCaseRow(name: useCase.name, detail: useCase.detail, selected: model.isActive(useCase)) { model.apply(useCase: useCase) }
            }
        }

        VStack(alignment: .leading, spacing: 10) {
            SectionLabel("Background")
            FlowRow {
                ForEach(BeautifyModel.BackgroundKind.allCases, id: \.rawValue) { kind in
                    ChipButton(title: kind.title, selected: model.kind == kind) { model.chooseKind(kind) }
                }
            }
            switch model.kind {
            case .gradient:
                gradientEditor
                FlowRow(spacing: 8) {
                    ForEach(Array(BeautifyStyle.gradients.enumerated()), id: \.offset) { _, g in
                        SwatchButton(name: g.name, fill: gradientFill(g.from, g.to, angle: model.style.angle), selected: isSelected(.gradient(from: g.from, to: g.to))) {
                            model.edit { $0.background = .gradient(from: g.from, to: g.to) }; model.commit(); model.ensureVisible()
                        }
                    }
                }
            case .color:
                colorEditor
                FlowRow(spacing: 8) {
                    ForEach(Array(BeautifyStyle.solids.enumerated()), id: \.offset) { _, c in
                        SwatchButton(name: c.name, fill: swiftUIColor(c.color), selected: isSelected(.solid(c.color))) {
                            model.edit { $0.background = .solid(c.color) }; model.commit(); model.ensureVisible()
                        }
                    }
                }
            case .wallpaper:
                FlowRow(spacing: 8) {
                    ForEach(Array(BeautifyStyle.wallpapers.enumerated()), id: \.offset) { _, w in
                        SwatchButton(name: w.name, fill: gradientFill(w.blobs[0].color, w.base), selected: isSelected(.wallpaper(base: w.base, blobs: w.blobs))) {
                            model.edit { $0.background = .wallpaper(base: w.base, blobs: w.blobs) }; model.commit(); model.ensureVisible()
                        }
                    }
                }
            case .picture:
                PictureDropZone(model: model)
            }
        }

        VStack(alignment: .leading, spacing: 10) {
            SectionLabel("Window")
            ChipButton(title: "No window", selected: model.style.frame == .none) { model.edit { $0.frame = .none }; model.commit() }
            ForEach([BeautifyFrame.Family.macOS, .windows, .linux, .browser, .other], id: \.rawValue) { family in
                HStack(alignment: .top, spacing: 8) {
                    Text(family.rawValue).font(.system(size: 12)).foregroundStyle(Color(editor: EditorTheme.muted))
                        .frame(width: 62, height: 30, alignment: .leading)
                    FlowRow {
                        ForEach(BeautifyFrame.frames(in: family), id: \.rawValue) { frame in
                            ChipButton(title: frame.title, selected: model.style.frame == frame) { model.edit { $0.frame = frame }; model.commit() }
                        }
                    }
                }
            }
            if model.style.frame.isBrowser {
                LabeledField(title: "Address", text: Binding(get: { model.style.windowURL }, set: { v in model.edit { $0.windowURL = v } }), onDone: model.commit)
            } else if model.style.frame != .none {
                LabeledField(title: "Window title", text: Binding(get: { model.style.windowTitle }, set: { v in model.edit { $0.windowTitle = v } }), onDone: model.commit)
            }
        }

        VStack(alignment: .leading, spacing: 10) {
            SectionLabel("Space around it")
            FlowRow {
                ForEach(Self.spacings, id: \.title) { option in
                    ChipButton(title: option.title, selected: Int(model.style.padding) == option.padding) { model.edit { $0.padding = Double(option.padding) }; model.commit() }
                }
            }
            DisclosureGroup(isExpanded: $fineTune) {
                VStack(spacing: 14) {
                    SliderRow(title: "Padding", value: Int(model.style.padding), range: 0...160, onEdit: { v in model.edit { $0.padding = Double(v) } }, onCommit: model.commit)
                    SliderRow(title: "Rounded corners", value: Int(model.style.cornerRadius), range: 0...32, onEdit: { v in model.edit { $0.cornerRadius = Double(v) } }, onCommit: model.commit)
                }.padding(.top, 10)
            } label: { Text("Fine-tune").font(.system(size: 13)).foregroundStyle(Color(editor: EditorTheme.muted)) }
        }

        VStack(alignment: .leading, spacing: 10) {
            SectionLabel("Shadow")
            FlowRow {
                ForEach(BeautifyShadow.allCases, id: \.rawValue) { shadow in
                    ChipButton(title: shadow.title, selected: model.style.shadow == shadow) { model.edit { $0.shadow = shadow }; model.commit() }
                }
            }
        }

        VStack(alignment: .leading, spacing: 10) {
            SectionLabel("Shape of the result")
            FlowRow {
                ForEach(Self.aspects, id: \.title) { aspect in
                    ChipButton(title: aspect.title, selected: model.style.aspectRatio == aspect.ratio) { model.edit { $0.aspectRatio = aspect.ratio }; model.commit() }
                }
            }
            Text("Result: \(model.outputDescription)").font(.system(size: 12)).monospacedDigit().foregroundStyle(Color(editor: EditorTheme.muted))
        }

        HStack(spacing: 8) {
            SecondaryButton(title: "Save as my look") { model.saveCurrentLook() }
            SecondaryButton(title: "Start over", action: model.reset)
        }
    }

    private static let spacings: [(title: String, padding: Int)] = [("None", 0), ("Tight", 24), ("Cozy", 48), ("Roomy", 96)]
    private static let aspects: [(title: String, ratio: Double?)] = [("As is", nil), ("1:1", 1), ("4:3", 4.0 / 3), ("16:9", 16.0 / 9), ("3:4", 3.0 / 4)]
}

private struct UseCaseRow: View {
    let name: String
    let detail: String
    var selected = false
    let action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(editor: EditorTheme.text))
                    Text(detail).font(.system(size: 11)).foregroundStyle(Color(editor: EditorTheme.muted))
                }
                Spacer()
                if selected { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Color(editor: EditorTheme.accentText)) }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selected ? Color(editor: EditorTheme.selection) : Color(editor: hovering ? EditorTheme.chip : EditorTheme.panelRaised)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color(editor: selected ? EditorTheme.accent : EditorTheme.border)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .accessibilityLabel("\(name). \(detail)")
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }
}

private struct LabeledField: View {
    let title: String
    @Binding var text: String
    let onDone: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 13)).foregroundStyle(Color(editor: EditorTheme.muted))
            TextField(title, text: $text, onEditingChanged: { editing in if !editing { onDone() } }, onCommit: onDone)
                .textFieldStyle(.roundedBorder).accessibilityLabel(title)
        }
    }
}

// MARK: - Auto-redact

struct AutoRedactPanel: View {
    @ObservedObject var model: AutoRedactModel

    var body: some View {
        PanelHeader(title: "Auto-redact", detail: "Finds private details in the picture. Review them, then hide. Nothing leaves this Mac.")

        VStack(alignment: .leading, spacing: 10) {
            SectionLabel("Look for")
            FlowRow {
                ForEach(PrivacyCategory.allCases) { category in
                    let count = model.phase == .done ? " (\(model.count(category)))" : ""
                    ChipButton(title: "\(category.title)\(count)", selected: model.enabled.contains(category)) { model.toggleCategory(category) }
                }
            }
        }

        VStack(alignment: .leading, spacing: 6) {
            SectionLabel(model.phase == .scanning ? "Looking" : "Found \(model.visible.count)")
            switch model.phase {
            case .scanning:
                HStack(spacing: 10) { ProgressView().controlSize(.small); Text("Reading the picture on this Mac").font(.system(size: 13)).foregroundStyle(Color(editor: EditorTheme.muted)) }
                    .frame(height: 36)
            case .idle, .done:
                if model.visible.isEmpty {
                    Text(model.phase == .done ? "Nothing private found. Try switching on more kinds above." : "").font(.system(size: 13))
                        .foregroundStyle(Color(editor: EditorTheme.muted)).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(model.visible) { finding in
                    FindingRow(finding: finding, checked: model.isChecked(finding), hot: model.hovered == finding.id) { model.toggle(finding) }
                }
            }
        }

        VStack(alignment: .leading, spacing: 10) {
            SectionLabel("Hide with")
            FlowRow {
                ForEach(RedactionMode.allCases, id: \.rawValue) { mode in
                    ChipButton(title: mode.title, selected: model.mode == mode) { model.mode = mode }
                }
            }
            Text(Self.note(model.mode)).font(.system(size: 12)).foregroundStyle(Color(editor: EditorTheme.muted)).fixedSize(horizontal: false, vertical: true)
            if model.mode != .solid && model.mode != .erase {
                FlowRow { ForEach(Array(["Low", "Medium", "High"].enumerated()), id: \.offset) { index, name in
                    ChipButton(title: name, selected: model.strengthLevel == index) { model.strengthLevel = index } } }
            }
        }

        PrimaryButton(title: model.checked.isEmpty ? "Nothing to hide" : "Hide \(model.checked.count) item\(model.checked.count == 1 ? "" : "s")", enabled: !model.checked.isEmpty) {
            model.hideChecked()
        }
        SecondaryButton(title: "Scan again") { model.scanIfNeeded(force: true) }
    }

    private static func note(_ mode: RedactionMode) -> String {
        switch mode {
        case .blur: "Soft and quick. Use High for anything private."
        case .pixelate: "Large blocks. Hard to read back."
        case .solid: "An opaque cover. Nothing of the original remains."
        case .erase: "Fills the spot with the background around it, as if nothing was there."
        }
    }
}

private struct FindingRow: View {
    let finding: PrivacyFinding
    let checked: Bool
    let hot: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 5, style: .continuous).fill(checked ? Color(editor: EditorTheme.accent) : .clear)
                    RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(checked ? Color.clear : Color(editor: EditorTheme.muted), lineWidth: 1.5)
                    if checked { Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(.white) }
                }
                .frame(width: 18, height: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(finding.text).font(.system(size: 13)).foregroundStyle(Color(editor: EditorTheme.text)).lineLimit(1).truncationMode(.middle)
                    if let reason = finding.reason {
                        Text(reason).font(.system(size: 11)).foregroundStyle(Color(editor: EditorTheme.muted)).lineLimit(1)
                    }
                }
                Spacer(minLength: 6)
                Text(finding.category.tag).font(.system(size: 12)).foregroundStyle(Color(nsColor: AutoRedactModel.colour(for: finding.category)))
            }
            .frame(height: finding.reason == nil ? 36 : 44).padding(.horizontal, 6).contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 8).fill(hot ? Color(editor: EditorTheme.chip) : .clear))
        }
        .buttonStyle(.plain)
        .help(finding.reason ?? finding.category.title)
        .accessibilityLabel("Hide \(finding.text)").accessibilityValue(checked ? "on" : "off")
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - Stamps

struct StampPanel: View {
    @ObservedObject var model: StampModel
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 4)
    private let smallColumns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 6)

    var body: some View {
        PanelHeader(title: "Stamps", detail: "Click a stamp, then click the picture to place it. Drag to size it.")
        FlowRow {
            ForEach(StampModel.Tab.allCases, id: \.rawValue) { tab in
                ChipButton(title: tab.title, selected: model.tab == tab) { model.tab = tab }
            }
        }
        switch model.tab {
        case .symbols: symbols
        case .emoji: emoji
        case .mine:
            Group { mine }
                .onDrop(of: [.fileURL], isTargeted: nil) { providers in model.addDropped(providers) }
        }
    }

    private var symbols: some View {
        LazyVGrid(columns: columns, spacing: 8) {
            ForEach(StampLibrary.symbols) { symbol in
                StampCell(selected: model.selected == .symbol(symbol.id), label: symbol.title) { model.choose(.symbol(symbol.id)) } content: {
                    StampSymbolIcon(path: symbol.path).frame(width: 26, height: 26)
                }
            }
        }
    }

    // MARK: Emoji

    @ViewBuilder private var emoji: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Color(editor: EditorTheme.muted)).accessibilityHidden(true)
            TextField("Search emoji", text: $model.query)
                .textFieldStyle(.plain).font(.system(size: 14))
                .onSubmit { if let first = model.visibleEmoji.first { model.choose(.emoji(model.display(first))) } }
                .accessibilityLabel("Search emoji")
            if model.isSearching {
                Button { model.query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Color(editor: EditorTheme.muted)) }
                    .buttonStyle(.plain).accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 10).frame(height: 34)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(editor: EditorTheme.panelRaised)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color(editor: EditorTheme.border)))

        if !model.isSearching {
            if !model.recents.items.isEmpty {
                HStack {
                    SectionLabel("Recent")
                    Spacer()
                    Button("Clear") { model.clearRecents() }.buttonStyle(.plain).font(.system(size: 11))
                        .foregroundStyle(Color(editor: EditorTheme.muted)).accessibilityLabel("Clear recent stamps")
                }
                LazyVGrid(columns: smallColumns, spacing: 6) {
                    ForEach(Array(model.recents.items.enumerated()), id: \.offset) { _, content in recentCell(content) }
                }
            }
            if !model.quickEmoji.isEmpty {
                SectionLabel("Quick")
                LazyVGrid(columns: smallColumns, spacing: 6) {
                    ForEach(model.quickEmoji) { entry in emojiCell(entry, size: 22, height: 38) }
                }
            }
            FlowRow {
                ForEach(EmojiCatalog.Category.allCases) { category in
                    ChipButton(title: category.icon + " " + category.title, selected: model.category == category) { model.category = category }
                }
            }
        }
        let results = model.visibleEmoji
        if results.isEmpty {
            Text("No emoji match “\(model.query)”.").font(.system(size: 13)).foregroundStyle(Color(editor: EditorTheme.muted))
                .frame(maxWidth: .infinity).padding(.vertical, 20)
        } else {
            LazyVGrid(columns: smallColumns, spacing: 6) {
                ForEach(results) { entry in emojiCell(entry, size: 22, height: 38) }
            }
        }
        HStack {
            Text("Skin tone").font(.system(size: 12)).foregroundStyle(Color(editor: EditorTheme.muted))
            Spacer()
            Picker("Skin tone", selection: Binding(get: { model.tone }, set: { model.setTone($0) })) {
                ForEach(EmojiCatalog.SkinTone.allCases, id: \.rawValue) { Text($0.title).tag($0) }
            }.labelsHidden().frame(width: 130)
        }
    }

    private func emojiCell(_ entry: EmojiCatalog.Entry, size: CGFloat, height: CGFloat) -> some View {
        let shown = model.display(entry)
        return StampCell(selected: model.selected == .emoji(shown), label: entry.name.capitalized, height: height) { model.choose(.emoji(shown)) } content: {
            Text(shown).font(.system(size: size))
        }
    }

    @ViewBuilder private func recentCell(_ content: StampContent) -> some View {
        switch content {
        case .emoji(let value):
            StampCell(selected: model.selected == content, label: EmojiCatalog.entry(for: value)?.name.capitalized ?? "Emoji", height: 38) { model.choose(content) } content: {
                Text(value).font(.system(size: 22))
            }
        case .symbol(let id):
            if let symbol = StampLibrary.symbol(id: id) {
                StampCell(selected: model.selected == content, label: symbol.title, height: 38) { model.choose(content) } content: {
                    StampSymbolIcon(path: symbol.path).frame(width: 20, height: 20)
                }
            }
        case .image: EmptyView()
        }
    }

    // MARK: My pictures

    @ViewBuilder private var mine: some View {
        if model.mine.isEmpty {
            Text("Add your own pictures (a logo, a sticker) and they show up here. You can also drop picture files onto this panel.")
                .font(.system(size: 13)).multilineTextAlignment(.center)
                .foregroundStyle(Color(editor: EditorTheme.muted)).frame(maxWidth: .infinity).padding(.vertical, 24).padding(.horizontal, 16)
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color(editor: EditorTheme.border), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        } else {
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(model.mine, id: \.self) { data in
                    StampCell(selected: model.selected == .image(data), label: "Your stamp") { model.choose(.image(data)) } content: {
                        if let image = NSImage(data: data) { Image(nsImage: image).resizable().scaledToFit().frame(width: 34, height: 34) }
                    }
                    .contextMenu { Button("Remove") { model.remove(data) } }
                }
            }
        }
        SecondaryButton(title: "Add your own images", icon: "plus") {
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.image]
            panel.allowsMultipleSelection = true
            if panel.runModal() == .OK { model.add(urls: panel.urls) }
        }
        SecondaryButton(title: "Paste image from clipboard", icon: "doc.on.clipboard") { model.addFromPasteboard() }
        SecondaryButton(title: "Show stamps folder", icon: "folder") {
            try? FileManager.default.createDirectory(at: model.customFolder, withIntermediateDirectories: true)
            NSWorkspace.shared.activateFileViewerSelecting([model.customFolder])
        }
    }
}

private struct StampCell<Content: View>: View {
    let selected: Bool
    let label: String
    var height: CGFloat = 56
    let action: () -> Void
    @ViewBuilder let content: Content
    var body: some View {
        Button(action: action) {
            content.foregroundStyle(Color(editor: selected ? EditorTheme.accentText : EditorTheme.text))
                .frame(maxWidth: .infinity).frame(height: height)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(selected ? Color(editor: EditorTheme.selection) : Color(editor: EditorTheme.panelRaised)))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color(editor: selected ? EditorTheme.accent : EditorTheme.border)))
        }
        .buttonStyle(.plain).help(label).accessibilityLabel(label)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }
}

private struct StampSymbolIcon: View {
    let path: String
    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / 24
            var transform = CGAffineTransform(scaleX: scale, y: scale)
            guard let cg = SVGPathParser.path(path).copy(using: &transform) else { return }
            context.stroke(Path(cg), with: .foreground, style: StrokeStyle(lineWidth: 1.8 * scale, lineCap: .round, lineJoin: .round))
        }
    }
}

// MARK: - Remove background

struct RemoveBackgroundPanel: View {
    @ObservedObject var model: RemoveBackgroundModel
    private static let backdrops: [(name: String, hex: String)] = [
        ("White", "#FFFFFF"), ("Light grey", "#E8EDF2"), ("Black", "#000000"), ("Blue", "#2F80ED"), ("Green", "#2FBF71"),
        ("Yellow", "#FFD166"), ("Red", "#E5383B"), ("Purple", "#7B61FF"),
    ]

    var body: some View {
        PanelHeader(title: "Remove background", detail: "Cuts out the main subject. It runs on this Mac and nothing is uploaded.")
        switch model.phase {
        case .idle: start
        case .working: working
        case .editing: editor
        case .failed(let message): failed(message)
        }
    }

    private var start: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !model.isAvailable {
                Text("Removing a background needs macOS 14 or later.").font(.system(size: 13)).foregroundStyle(Color(editor: EditorTheme.muted))
            }
            PrimaryButton(title: "Remove background", enabled: model.isAvailable) { model.detect() }
            SecondaryButton(title: model.hasUsableSelection ? "Cut out my selected area" : "Paint the subject by hand") { model.startManually() }
            VStack(alignment: .leading, spacing: 6) {
                SectionLabel("Works best on")
                Text("Photos of a person, a pet or a product, with the subject clearly apart from what is behind it.").font(.system(size: 12))
                    .foregroundStyle(Color(editor: EditorTheme.muted)).fixedSize(horizontal: false, vertical: true)
                Text("You can see and fix the result before anything changes.").font(.system(size: 12))
                    .foregroundStyle(Color(editor: EditorTheme.muted)).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var working: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) { ProgressView().controlSize(.small); Text("Finding the subject").font(.system(size: 13)).foregroundStyle(Color(editor: EditorTheme.text)) }
                .frame(height: 40)
            SecondaryButton(title: "Cancel") { model.cancel() }
        }
    }

    private func failed(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color(red: 0.96, green: 0.62, blue: 0.1))
                Text(message).font(.system(size: 13)).foregroundStyle(Color(editor: EditorTheme.text)).fixedSize(horizontal: false, vertical: true)
            }
            PrimaryButton(title: model.hasUsableSelection ? "Cut out my selected area" : "Paint the subject by hand") { model.startManually() }
            Text(model.hasUsableSelection ? "Uses the area you outlined; then fine-tune the edges with the Keep and Erase brush."
                                          : "Start from nothing and paint over what to keep. Tip: outline it with Area or Lasso first, and it starts from that.")
                .font(.system(size: 12)).foregroundStyle(Color(editor: EditorTheme.muted)).fixedSize(horizontal: false, vertical: true)
            SecondaryButton(title: "Try again") { model.cancel(); model.detect() }
            SecondaryButton(title: "Close") { model.cancel() }
        }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel("Compare")
                FlowRow {
                    ChipButton(title: "Result", selected: !model.showOriginal) { model.showOriginal = false }
                    ChipButton(title: "Original", selected: model.showOriginal) { model.showOriginal = true }
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel("Touch up")
                FlowRow {
                    ChipButton(title: "Keep", selected: model.keepBrush) { model.keepBrush = true }
                    ChipButton(title: "Erase", selected: !model.keepBrush) { model.keepBrush = false }
                }
                Text(model.keepBrush ? "Paint over a part that was cut by mistake to bring it back." : "Paint over what is left of the background to remove it.")
                    .font(.system(size: 12)).foregroundStyle(Color(editor: EditorTheme.muted)).fixedSize(horizontal: false, vertical: true)
                SliderRow(title: "Brush size", value: model.brushSize, range: 4...200, unit: " px",
                          onEdit: { model.brushSize = $0 }, onCommit: {})
                Text("Hold Option while painting to switch between Keep and Erase.").font(.system(size: 12))
                    .foregroundStyle(Color(editor: EditorTheme.muted)).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel("Edges")
                SliderRow(title: "Soften", value: model.feather, range: 0...12, unit: " px", onEdit: { model.feather = $0 }, onCommit: {})
                SliderRow(title: "Shift edge", value: model.edgeShift, range: -8...8, unit: " px", onEdit: { model.edgeShift = $0 }, onCommit: {})
                Text("Pull the edge in (negative) to lose a light or dark fringe left from the old background.").font(.system(size: 12))
                    .foregroundStyle(Color(editor: EditorTheme.muted)).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    SectionLabel("Behind the subject")
                    Spacer()
                    Text(model.fill == .transparent ? "Transparent" : String(model.fillColor.hex.prefix(7)))
                        .font(.system(size: 12, design: .monospaced)).foregroundStyle(Color(editor: EditorTheme.muted))
                }
                FlowRow(spacing: 8) {
                    BackdropSwatch(name: "Transparent", selected: model.fill == .transparent, fill: AnyView(Checkerboard())) { model.fill = .transparent }
                    ForEach(Self.backdrops, id: \.name) { item in
                        if let color = RGBAColor(hex: item.hex) {
                            BackdropSwatch(name: item.name, selected: model.fill == .color && model.fillColor == color, fill: AnyView(swiftUIColor(color))) {
                                model.fillColor = color; model.fill = .color
                            }
                        }
                    }
                    ColorPicker("Custom color", selection: Binding(get: { swiftUIColor(model.fillColor) }, set: { model.fillColor = rgba($0); model.fill = .color }),
                                supportsOpacity: false).labelsHidden().help("Pick any color")
                    Button { model.beginPick() } label: {
                        Image(systemName: "eyedropper").font(.system(size: 13, weight: .medium)).frame(width: 34, height: 34)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(editor: EditorTheme.panelRaised)))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color(editor: EditorTheme.border)))
                    }
                    .buttonStyle(.plain).help("Pick a color from the picture").accessibilityLabel("Pick a color from the picture")
                }
                Text(model.fill == .transparent ? "The area behind stays see-through (shown as a checkerboard)." : "The subject is placed on this color.")
                    .font(.system(size: 12)).foregroundStyle(Color(editor: EditorTheme.muted)).fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 8) {
                PrimaryButton(title: "Apply") { model.apply() }
                HStack(spacing: 8) {
                    SecondaryButton(title: "Cancel") { model.cancel() }
                    SecondaryButton(title: "Start over") { model.startOver() }
                }
                Text("Apply is one step: Undo brings the background back.").font(.system(size: 12)).foregroundStyle(Color(editor: EditorTheme.muted))
            }
        }
    }
}

/// A checkerboard, the usual sign for "transparent".
private struct Checkerboard: View {
    var body: some View {
        Canvas { context, size in
            let cell: CGFloat = 6
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
            for row in 0..<Int(size.height / cell + 1) {
                for column in 0..<Int(size.width / cell + 1) where (row + column) % 2 == 0 {
                    context.fill(Path(CGRect(x: CGFloat(column) * cell, y: CGFloat(row) * cell, width: cell, height: cell)), with: .color(Color(white: 0.8)))
                }
            }
        }
    }
}

private struct BackdropSwatch: View {
    let name: String
    let selected: Bool
    let fill: AnyView
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            fill.frame(width: 34, height: 34).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color(editor: EditorTheme.border)))
                .overlay { if selected { Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(.white).shadow(color: .black.opacity(0.6), radius: 2) } }
                .padding(2)
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(selected ? Color(editor: EditorTheme.accentText) : .clear, lineWidth: 2))
        }
        .buttonStyle(.plain).help(name).accessibilityLabel(name)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }
}

// MARK: - Layout helper

/// Chips that wrap onto the next line when the panel is full.
struct FlowRow<Content: View>: View {
    var spacing: CGFloat = 6
    @ViewBuilder let content: Content
    var body: some View { FlowLayout(spacing: spacing) { content } }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 280
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            x += size.width + spacing; rowHeight = max(rowHeight, size.height); maxX = max(maxX, x - spacing)
        }
        return CGSize(width: maxX, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX { x = bounds.minX; y += rowHeight + spacing; rowHeight = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing; rowHeight = max(rowHeight, size.height)
        }
    }
}
