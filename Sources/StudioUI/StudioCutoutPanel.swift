import AppKit
import DesignSystem
import StudioEngine
import SwiftUI
import UniformTypeIdentifiers

/// Removing the background of the picked clip.
struct StudioCutoutPanel: View {
    @ObservedObject var document: StudioDocument

    var body: some View {
        let cutout = document.activeCutout
        VStack(alignment: .leading, spacing: 14) {
            StudioCard(title: "Background removal", symbol: "person.and.background.dotted") {
                if let name = document.activeClipName { Text(name).font(.system(size: 12, weight: .semibold)) }
                Toggle("Remove the background", isOn: Binding(get: { cutout != nil }, set: { on in
                    document.setCutout(on ? "Remove background" : "Keep background") { $0 = on ? Cutout() : nil }
                })).toggleStyle(.switch)
                Text("Done on this Mac. Nothing is uploaded and the file is not changed.")
                    .font(.system(size: 11)).foregroundStyle(Color(Theme.textSecondary)).fixedSize(horizontal: false, vertical: true)
            }
            if let cutout {
                StudioCard(title: "What to keep", symbol: "person.crop.rectangle") {
                    Picker("Keep", selection: Binding(get: { cutout.subject }, set: { value in document.setCutout("Keep \(value.title.lowercased())") { $0?.subject = value } })) {
                        ForEach(Cutout.Subject.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().disabled(!Cutout.anythingIsAvailable)
                    if let progress = document.maskProgress {
                        ProgressView(value: progress) { Text("Looking through the video…").font(.system(size: 11)) }
                        Button("Stop") { document.setCutout("Keep people") { $0?.subject = .people }; document.cancelMasks() }.controlSize(.small)
                    }
                    if let message = document.maskMessage { Text(message).font(.system(size: 11)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
                    Text(cutout.subject == .people ? "Finds people as the video plays. For pets, products and other things choose “Any subject”." :
                            (Cutout.anythingIsAvailable ? "Looks through the whole video once, then plays smoothly." : "Needs macOS 14 or later."))
                        .font(.system(size: 11)).foregroundStyle(Color(Theme.textSecondary)).fixedSize(horizontal: false, vertical: true)
                    StudioSlider(title: "Soft edge", value: cutout.feather, range: 0...1, neutral: 0.25, document: document) { value in
                        document.setCutout("Edge softness") { $0?.feather = value }
                    }
                }
                StudioCard(title: "Put behind", symbol: "square.stack") {
                    Picker("Behind", selection: Binding(get: { cutout.behind }, set: { value in
                        document.setCutout("\(value.title) background") { $0?.behind = value }
                        if value == .image, cutout.imagePath == nil { choosePicture() }
                    })) {
                        ForEach(Cutout.Behind.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    if cutout.behind == .color {
                        ColorPicker("Colour", selection: Binding(get: { Color(red: cutout.color.red, green: cutout.color.green, blue: cutout.color.blue) }, set: { picked in
                            guard let rgb = NSColor(picked).usingColorSpace(.sRGB) else { return }
                            document.setCutout("Background colour") { $0?.color = TextColor(rgb.redComponent, rgb.greenComponent, rgb.blueComponent) }
                        }), supportsOpacity: false)
                    }
                    if cutout.behind == .image {
                        Button(cutout.imagePath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Choose a picture…") { choosePicture() }
                    }
                    if cutout.behind == .transparent {
                        Text("Shows black here. Export as MOV to keep it see-through.").font(.system(size: 11)).foregroundStyle(Color(Theme.textSecondary))
                    }
                }
            }
        }
        .disabled(!document.isLoaded)
    }

    private func choosePicture() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.message = "Choose a picture to put behind"
        if panel.runModal() == .OK, let url = panel.url { document.setCutout("Background picture") { $0?.behind = .image; $0?.imagePath = url.standardizedFileURL.path } }
    }
}
