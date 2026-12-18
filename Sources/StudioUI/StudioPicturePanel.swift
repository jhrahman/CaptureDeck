import DesignSystem
import StudioEngine
import SwiftUI

/// The Crop tool: the shape of the finished video, and how the picked clip is cropped, turned and placed on it.
struct StudioPicturePanel: View {
    @ObservedObject var document: StudioDocument
    @State private var customWidth = 1920
    @State private var customHeight = 1080
    @State private var keepShape = false

    private var look: ClipLook { document.activeLook }
    private var canvas: CanvasSpec? { document.sequence.canvas }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            sizeCard
            cropCard
            placementCard
        }
        .disabled(!document.isLoaded)
        .onAppear { sync() }
        .onChange(of: canvas) { _ in sync() }
    }

    private func sync() {
        let size = canvas?.size ?? document.videoSize
        if size.width > 0 { (customWidth, customHeight) = (Int(size.width), Int(size.height)) }
    }

    // MARK: Size of the video

    private var sizeCard: some View {
        StudioCard(title: "Video size", symbol: "aspectratio") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                chip("Original", ratio: document.videoSize.height > 0 ? document.videoSize.width / document.videoSize.height : 16.0 / 9, on: canvas == nil) { document.setCanvas(nil) }
                ForEach(CanvasSpec.shapes, id: \.name) { shape in
                    chip(shape.name, ratio: shape.ratio, on: canvas?.name == shape.name) {
                        document.setCanvas(.shape(shape.name, ratio: shape.ratio, video: document.videoSize))
                    }
                }
            }
            Menu {
                ForEach(CanvasSpec.social, id: \.self) { spec in
                    Button("\(spec.name)  (\(spec.width) × \(spec.height))") { document.setCanvas(spec) }
                }
            } label: {
                Label(CanvasSpec.social.first { $0 == canvas }?.name ?? "Social media sizes", systemImage: "person.2.crop.square.stack")
            }
            .help("YouTube, Instagram, TikTok, Facebook, Snapchat, LinkedIn, X, Pinterest")
            HStack(spacing: 6) {
                TextField("Width", value: $customWidth, format: .number.grouping(.never)).textFieldStyle(.roundedBorder).frame(width: 64).accessibilityLabel("Width")
                Text("×").foregroundStyle(Color(Theme.textSecondary))
                TextField("Height", value: $customHeight, format: .number.grouping(.never)).textFieldStyle(.roundedBorder).frame(width: 64).accessibilityLabel("Height")
                Button("Set") { document.setCanvas(CanvasSpec(name: "Custom", width: customWidth, height: customHeight)) }.help("Use this width and height")
            }
            .onSubmit { document.setCanvas(CanvasSpec(name: "Custom", width: customWidth, height: customHeight)) }
            if let canvas { Text("\(canvas.name): \(canvas.width) × \(canvas.height) pixels").font(.system(size: 11)).foregroundStyle(Color(Theme.textSecondary)) }
        }
    }

    /// A choice drawn as the shape it gives.
    private func chip(_ title: String, ratio: Double, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                RoundedRectangle(cornerRadius: 2).strokeBorder(on ? Color(Theme.accent) : Color(Theme.textSecondary), lineWidth: 1.5)
                    .frame(width: ratio >= 1 ? 24 : 24 * ratio, height: ratio >= 1 ? 24 / ratio : 24).frame(height: 24)
                Text(title).font(.system(size: 10, weight: on ? .bold : .regular))
            }
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(RoundedRectangle(cornerRadius: 6).fill(on ? Color(Theme.accent).opacity(0.14) : Color.primary.opacity(0.06)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: Crop and turn

    private var cropCard: some View {
        StudioCard(title: "Crop and rotate", symbol: "crop") {
            if let name = document.activeClipName { Text(name).font(.system(size: 11)).foregroundStyle(Color(Theme.textSecondary)) }
            if document.cropEditing == nil {
                Button { document.beginCrop() } label: { Label("Crop", systemImage: "crop").frame(maxWidth: .infinity) }
                    .controlSize(.large).help("Drag a box on the picture (C)")
            } else {
                Button { document.endCrop() } label: { Label("Done", systemImage: "checkmark").frame(maxWidth: .infinity) }
                    .controlSize(.large).buttonStyle(.borderedProminent).tint(Color(Theme.accent)).help("Return")
                Menu {
                    Button("Free") { keepShape = false }
                    Button("Original shape") { shape(nil) }
                    ForEach(CanvasSpec.shapes, id: \.name) { item in Button(item.name) { shape(item.ratio) } }
                } label: { Label("Crop to a shape", systemImage: "rectangle.ratio.16.to.9") }
                Toggle("Keep this shape while dragging", isOn: Binding(get: { keepShape || document.cropKeepsShape }, set: { keepShape = $0; document.cropKeepsShape = $0 }))
                    .font(.system(size: 11))
            }
            HStack(spacing: 6) {
                iconButton("rotate.left", "Turn left") { document.rotate(clockwise: false) }
                iconButton("rotate.right", "Turn right") { document.rotate(clockwise: true) }
                iconButton("arrow.left.and.right.righttriangle.left.righttriangle.right", "Flip left to right", on: look.flipHorizontal) { document.flip(horizontal: true) }
                iconButton("arrow.up.and.down.righttriangle.up.righttriangle.down", "Flip top to bottom", on: look.flipVertical) { document.flip(horizontal: false) }
            }
            StudioSlider(title: "Straighten", value: look.straighten, range: -45...45, neutral: 0, format: { String(format: "%+.1f°", $0) }, document: document) { value in
                document.setLook("Straighten") { $0.straighten = value }
            }
        }
    }

    private func shape(_ ratio: Double?) {
        guard let span = document.cropEditing else { return }
        let size = LookGeometry.turned(document.clipSize(in: span), look)
        let own = size.width / max(size.height, 1)
        document.setCrop(CropDrag.centered(aspect: (ratio ?? own) / own))
        keepShape = true; document.cropKeepsShape = true
    }

    // MARK: Placement

    private var placementCard: some View {
        StudioCard(title: "Placement", symbol: "rectangle.center.inset.filled") {
            Picker("Fit", selection: Binding(get: { look.fit }, set: { value in document.setLook("\(value.title) the picture") { $0.fit = value } })) {
                ForEach(FitMode.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            StudioSlider(title: "Zoom", value: look.zoom, range: 1...4, neutral: 1, format: { String(format: "%.2f×", $0) }, document: document) { value in
                document.setLook("Zoom the picture") { $0.zoom = value }
            }
            StudioSlider(title: "Across", value: look.panX, range: -1...1, neutral: 0, format: { String(format: "%+.0f", $0 * 100) }, document: document) { value in
                document.setLook("Move the picture") { $0.panX = value }
            }
            StudioSlider(title: "Down", value: look.panY, range: -1...1, neutral: 0, format: { String(format: "%+.0f", $0 * 100) }, document: document) { value in
                document.setLook("Move the picture") { $0.panY = value }
            }
            Picker("Around it", selection: Binding(get: { look.backdrop.kind }, set: { value in document.setLook("Around the picture") { $0.backdrop.kind = value } })) {
                ForEach(CanvasBackdrop.Kind.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            if look.backdrop.kind == .color {
                ColorPicker("Colour", selection: Binding(get: { Color(red: look.backdrop.red, green: look.backdrop.green, blue: look.backdrop.blue) }, set: { colour in
                    guard let rgb = NSColor(colour).usingColorSpace(.sRGB) else { return }
                    document.setLook("Colour around the picture") { $0.backdrop.red = rgb.redComponent; $0.backdrop.green = rgb.greenComponent; $0.backdrop.blue = rgb.blueComponent }
                }), supportsOpacity: false)
            }
            HStack {
                Button("Reset") { document.resetLook() }.disabled(look.isPlain)
                Spacer()
                if document.timeline.clips.count > 1 { Button("Apply to all clips") { document.applyLookToAllClips() } }
            }
        }
    }

    private func iconButton(_ symbol: String, _ title: String, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14)).frame(maxWidth: .infinity, minHeight: 28)
                .background(RoundedRectangle(cornerRadius: 6).fill(on ? Color(Theme.accent).opacity(0.2) : Color.primary.opacity(0.08)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(title).accessibilityLabel(title).accessibilityAddTraits(on ? .isSelected : [])
    }
}
