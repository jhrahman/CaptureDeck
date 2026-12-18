import AppKit
import DesignSystem
import StudioEngine
import SwiftUI
import UniformTypeIdentifiers

/// Adding titles and pictures, and styling the one that is picked.
struct StudioTextPanel: View {
    @ObservedObject var document: StudioDocument
    private static let families: [String] = NSFontManager.shared.availableFontFamilies.filter { !$0.hasPrefix(".") }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            StudioCard(title: "Add", symbol: "plus.circle") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                    ForEach(TextPreset.allCases, id: \.self) { preset in tile(preset.title, symbol: symbol(preset)) { document.addText(preset) } }
                }
                HStack {
                    Button { choosePicture() } label: { Label("Picture or logo", systemImage: "photo.badge.plus").frame(maxWidth: .infinity) }
                    Button { document.addAnnotation(.box) } label: { Label("Box", systemImage: "rectangle.dashed") }
                }
            }
            if !document.annotations.isEmpty {
                StudioCard(title: "On the video", symbol: "square.3.layers.3d") {
                    ForEach(document.annotations) { item in row(item) }
                }
            }
            if let item = document.pickedLabel { editor(item) }
            Text("Drag text on the preview to move it, drag its corner to resize, double-click to type.")
                .font(.system(size: 11)).foregroundStyle(Color(Theme.textSecondary)).fixedSize(horizontal: false, vertical: true)
        }
        .disabled(!document.isLoaded)
    }

    private func symbol(_ preset: TextPreset) -> String {
        switch preset {
        case .label: "tag"
        case .title: "textformat.size.larger"
        case .subtitle: "textformat.size.smaller"
        case .lowerThird: "rectangle.bottomthird.inset.filled"
        case .callout: "bubble.left"
        case .bigCaption: "captions.bubble"
        }
    }

    private func tile(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 15)).frame(height: 18)
                Text(title).font(.system(size: 10)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help("Add at the playhead")
    }

    private func row(_ item: StudioAnnotation) -> some View {
        let on = item.id == document.selectedLabel
        return HStack(spacing: 8) {
            Image(systemName: item.kind == .text ? "textformat" : (item.kind == .image ? "photo" : (item.kind == .box ? "rectangle.dashed" : "scribble.variable"))).frame(width: 16)
            Text(item.kind == .text ? item.text.replacingOccurrences(of: "\n", with: " ") : (item.kind == .image ? item.text : item.kind.title))
                .font(.system(size: 12, weight: on ? .semibold : .regular)).lineLimit(1)
            Spacer()
            Text(Timecode.text(item.span.start)).font(.system(size: 10, design: .monospaced)).foregroundStyle(Color(Theme.textSecondary))
            Button { document.removeAnnotation(item.id) } label: { Image(systemName: "xmark.circle.fill").frame(width: 22, height: 22) }
                .buttonStyle(.plain).foregroundStyle(Color(Theme.textSecondary)).help("Remove").accessibilityLabel("Remove")
        }
        .padding(.horizontal, 6).frame(minHeight: 28)
        .background(RoundedRectangle(cornerRadius: 6).fill(on ? Color(Theme.accent).opacity(0.18) : .clear))
        .contentShape(Rectangle())
        .onTapGesture {
            document.selectedLabel = item.id
            document.pause()
            if !item.span.contains(document.playhead) { document.seek(toSource: min(item.span.start + 0.5, (item.span.start + item.span.end) / 2)) }
        }
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private func editor(_ item: StudioAnnotation) -> some View {
        let style = item.style ?? TextStyle()
        if item.kind == .text {
            StudioCard(title: "Text", symbol: "character.cursor.ibeam") {
                CommitTextBox(text: item.text) { value in document.changeLabel(item.id, "Text") { $0.text = value } }.id(item.id)
                Picker("Font", selection: Binding(get: { style.family ?? "" }, set: { value in document.changeStyle(item.id) { $0.family = value.isEmpty ? nil : value } })) {
                    Text("System").tag("")
                    ForEach(Self.families, id: \.self) { Text($0).tag($0) }
                }
                HStack(spacing: 6) {
                    toggle("bold", "Bold", style.bold) { document.changeStyle(item.id) { $0.bold.toggle() } }
                    toggle("italic", "Italic", style.italic) { document.changeStyle(item.id) { $0.italic.toggle() } }
                    toggle("shadow", "Shadow", style.shadow) { document.changeStyle(item.id) { $0.shadow.toggle() } }
                    Spacer()
                    ForEach(TextStyle.Alignment.allCases, id: \.self) { side in
                        toggle("text.align\(side.rawValue)", "Align \(side.rawValue)", style.alignment == side) { document.changeStyle(item.id) { $0.alignment = side } }
                    }
                }
                StudioSlider(title: "Size", value: item.size, range: 0.02...0.25, neutral: 0.05, format: { String(format: "%.0f", $0 * 1000) }, document: document) { value in
                    document.changeLabel(item.id, "Text size") { $0.size = value }
                }
                colorRow("Colour", style.color) { value in document.changeStyle(item.id) { $0.color = value } }
                colorRow("Panel", style.backColor) { value in document.changeStyle(item.id) { $0.backColor = value } }
                StudioSlider(title: "Panel", value: style.backOpacity, range: 0...1, neutral: 0.72, document: document) { value in document.changeStyle(item.id) { $0.backOpacity = value } }
                StudioSlider(title: "Outline", value: style.outline, range: 0...0.2, neutral: 0, format: { String(format: "%.0f", $0 * 100) }, document: document) { value in
                    document.changeStyle(item.id) { $0.outline = value }
                }
                if style.outline > 0 { colorRow("Outline", style.outlineColor) { value in document.changeStyle(item.id) { $0.outlineColor = value } } }
                StudioSlider(title: "Line space", value: style.lineSpacing, range: 0.8...2, neutral: 1, format: { String(format: "%.1f", $0) }, document: document) { value in
                    document.changeStyle(item.id) { $0.lineSpacing = value }
                }
            }
        }
        if item.kind == .image || item.kind == .box {
            StudioCard(title: item.kind.title, symbol: item.kind == .image ? "photo" : "rectangle.dashed") {
                StudioSlider(title: "Size", value: item.size, range: 0.03...0.9, neutral: item.kind == .image ? 0.18 : 0.25, document: document) { value in
                    document.changeLabel(item.id, "Size") { $0.size = value }
                }
                if item.kind == .image {
                    StudioSlider(title: "Opacity", value: item.opacityLevel ?? 1, range: 0.05...1, neutral: 1, document: document) { value in
                        document.changeLabel(item.id, "Opacity") { $0.opacityLevel = value }
                    }
                }
            }
        }
        StudioCard(title: "Timing and movement", symbol: "timer") {
            HStack(spacing: 6) {
                Button { document.setSpan(TimeSpan(min(document.playhead, item.span.end - 0.3), item.span.end), ofText: item.id) } label: { Text("Start here").frame(maxWidth: .infinity) }
                Button { document.setSpan(TimeSpan(item.span.start, max(document.playhead, item.span.start + 0.3)), ofText: item.id) } label: { Text("End here").frame(maxWidth: .infinity) }
                Button { document.setSpan(TimeSpan(0, document.timeline.sourceDuration), ofText: item.id) } label: { Text("Always") }
            }.controlSize(.small)
            animation("In", item.animationIn) { value in document.changeLabel(item.id, "Animation in") { $0.animationIn = value } }
            animation("Out", item.animationOut) { value in document.changeLabel(item.id, "Animation out") { $0.animationOut = value } }
            StudioSlider(title: "Over", value: item.animationSeconds ?? 0.4, range: 0.1...2, neutral: 0.4, format: { String(format: "%.1f s", $0) }, document: document) { value in
                document.changeLabel(item.id, "Animation length") { $0.animationSeconds = value }
            }
            HStack {
                Button("Duplicate") { document.duplicateLabel(item.id) }
                Spacer()
                Button("Remove") { document.removeAnnotation(item.id) }
            }
        }
    }

    private func animation(_ title: String, _ value: TextAnimation?, set: @escaping (TextAnimation?) -> Void) -> some View {
        Picker(title, selection: Binding(get: { value ?? .fade }, set: { set($0 == .fade ? nil : $0) })) {
            ForEach(TextAnimation.allCases, id: \.self) { Text($0.title).tag($0) }
        }
    }

    private func toggle(_ symbol: String, _ title: String, _ on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 28, height: 26)
                .background(RoundedRectangle(cornerRadius: 5).fill(on ? Color(Theme.accent).opacity(0.25) : Color.primary.opacity(0.08)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(title).accessibilityLabel(title).accessibilityAddTraits(on ? .isSelected : [])
    }

    private func colorRow(_ title: String, _ value: TextColor, set: @escaping (TextColor) -> Void) -> some View {
        let swatches: [TextColor] = [.white, .black, .yellow, TextColor(1, 0.27, 0.23), TextColor(0.2, 0.78, 0.35), TextColor(0.11, 0.53, 0.9)]
        return HStack(spacing: 6) {
            Text(title).font(.system(size: 11)).frame(width: 46, alignment: .leading)
            ForEach(swatches, id: \.self) { color in
                Button { set(color) } label: {
                    Circle().fill(Color(red: color.red, green: color.green, blue: color.blue)).frame(width: 18, height: 18)
                        .overlay(Circle().strokeBorder(value == color ? Color(Theme.accent) : Color.primary.opacity(0.25), lineWidth: value == color ? 2.5 : 1))
                }
                .buttonStyle(.plain).accessibilityLabel("\(title) colour")
            }
            ColorPicker("", selection: Binding(get: { Color(red: value.red, green: value.green, blue: value.blue) }, set: { picked in
                if let rgb = NSColor(picked).usingColorSpace(.sRGB) { set(TextColor(rgb.redComponent, rgb.greenComponent, rgb.blueComponent)) }
            }), supportsOpacity: false).labelsHidden().accessibilityLabel("Other \(title.lowercased()) colour")
        }
    }

    private func choosePicture() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.message = "Choose a picture or logo to put on the video"
        if panel.runModal() == .OK, let url = panel.url { document.addPictureOverlay(url) }
    }
}

/// A box for a few lines of text, saved when Return is pressed or it is left. Option-Return starts a new line.
struct CommitTextBox: View {
    let text: String
    let commit: (String) -> Void
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("Text", text: $draft, axis: .vertical)
            .textFieldStyle(.roundedBorder).lineLimit(1...4).focused($focused)
            .onSubmit { save() }
            .onChange(of: focused) { if !$0 { save() } }
            .onChange(of: text) { draft = $0 }
            .onAppear { draft = text }
            .onDisappear { save() }
    }

    private func save() { if draft != text, !draft.isEmpty { commit(draft) } }
}

/// How captions look on the video.
struct CaptionLookControls: View {
    @ObservedObject var document: StudioDocument

    var body: some View {
        let look = document.captionLook
        VStack(alignment: .leading, spacing: 8) {
            Picker("Place", selection: Binding(get: { look.place }, set: { value in document.setCaptionLook { $0.place = value } })) {
                ForEach(CaptionLook.Place.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
            }.pickerStyle(.segmented)
            Picker("Size", selection: Binding(get: { look.size }, set: { value in document.setCaptionLook { $0.size = value } })) {
                Text("Small").tag(0.035); Text("Normal").tag(0.045); Text("Large").tag(0.06)
            }.pickerStyle(.segmented)
            Picker("Style", selection: Binding(get: { look.style.backOpacity > 0 ? 0 : (look.style.outline > 0 ? 1 : 2) }, set: { value in
                document.setCaptionLook {
                    var style = TextStyle()
                    if value == 1 { style.backOpacity = 0; style.outline = 0.1 }
                    if value == 2 { style.backOpacity = 0; style.shadow = true; style.color = .yellow }
                    $0.style = style
                }
            })) {
                Text("On a panel").tag(0); Text("Outlined").tag(1); Text("Yellow").tag(2)
            }.pickerStyle(.segmented)
        }
    }
}
