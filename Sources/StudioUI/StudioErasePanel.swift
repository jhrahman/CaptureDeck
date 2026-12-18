import DesignSystem
import StudioEngine
import SwiftUI

/// Taking out logos, watermarks, popups and other things.
struct StudioErasePanel: View {
    @ObservedObject var document: StudioDocument

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            StudioCard(title: "Erase", symbol: "eraser") {
                if document.isErasing {
                    Button { document.endErasing() } label: { Label("Done", systemImage: "checkmark").frame(maxWidth: .infinity) }
                        .controlSize(.large).buttonStyle(.borderedProminent).tint(Color(Theme.accent))
                    Text("Drag on the picture to draw a box around what should go.").font(.system(size: 11)).foregroundStyle(Color(Theme.textSecondary))
                } else {
                    Button { document.beginErasing() } label: { Label("Mark something", systemImage: "plus.viewfinder").frame(maxWidth: .infinity) }
                        .controlSize(.large)
                    Text("Draw a box over a logo, watermark or popup. Works best on plain or softly shaded backgrounds. The file is not changed.")
                        .font(.system(size: 11)).foregroundStyle(Color(Theme.textSecondary)).fixedSize(horizontal: false, vertical: true)
                }
            }
            if !document.erases.isEmpty {
                StudioCard(title: "Boxes", symbol: "square.dashed") {
                    ForEach(Array(document.erases.enumerated()), id: \.element.id) { index, item in row(index, item) }
                }
            }
            if let item = document.pickedErase { editor(item) }
            if let progress = document.eraseProgress {
                ProgressView(value: progress) { Text("Looking through the video…").font(.system(size: 11)) }
                Button("Stop") { document.cancelErasePass() }.controlSize(.small)
            }
            if let message = document.eraseMessage { Text(message).font(.system(size: 11)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
        }
        .disabled(!document.isLoaded)
        .onAppear { document.makeMissingPlates() }
    }

    private func row(_ index: Int, _ item: EraseItem) -> some View {
        let on = item.id == document.selectedErase
        return HStack(spacing: 8) {
            Image(systemName: "square.dashed").frame(width: 16)
            Text("Box \(index + 1), \(item.method.title.lowercased())").font(.system(size: 12, weight: on ? .semibold : .regular)).lineLimit(1)
            Spacer()
            Text(Timecode.text(item.span.start)).font(.system(size: 10, design: .monospaced)).foregroundStyle(Color(Theme.textSecondary))
            Button { document.removeErase(item.id) } label: { Image(systemName: "xmark.circle.fill").frame(width: 22, height: 22) }
                .buttonStyle(.plain).foregroundStyle(Color(Theme.textSecondary)).help("Remove").accessibilityLabel("Remove box \(index + 1)")
        }
        .padding(.horizontal, 6).frame(minHeight: 28)
        .background(RoundedRectangle(cornerRadius: 6).fill(on ? Color(Theme.accent).opacity(0.18) : .clear))
        .contentShape(Rectangle())
        .onTapGesture {
            document.selectedErase = item.id
            if !item.span.contains(document.playhead) { document.seek(toSource: item.span.start + 0.05) }
        }
    }

    private func editor(_ item: EraseItem) -> some View {
        StudioCard(title: "How to remove it", symbol: "wand.and.stars") {
            Picker("Method", selection: Binding(get: { item.method }, set: { document.setEraseMethod($0, of: item.id) })) {
                ForEach(EraseItem.Method.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Text(hint(item.method)).font(.system(size: 11)).foregroundStyle(Color(Theme.textSecondary)).fixedSize(horizontal: false, vertical: true)
            if item.method == .background, document.readyPlates[item.id] == nil, document.eraseProgress == nil {
                Button("Look through the video") { document.makePlate(for: item.id) }.controlSize(.small)
            }
            if item.method == .blur || item.method == .pixelate {
                StudioSlider(title: "Strength", value: item.strength, range: 0...1, neutral: 0.6, document: document) { value in
                    document.changeErase(item.id, "Strength") { $0.strength = value }
                }
            }
            if item.method == .cover {
                ColorPicker("Colour", selection: Binding(get: { Color(red: item.color.red, green: item.color.green, blue: item.color.blue) }, set: { picked in
                    guard let rgb = NSColor(picked).usingColorSpace(.sRGB) else { return }
                    document.changeErase(item.id, "Cover colour") { $0.color = TextColor(rgb.redComponent, rgb.greenComponent, rgb.blueComponent) }
                }), supportsOpacity: false)
            }
            StudioSlider(title: "Soft edge", value: item.feather, range: 0...1, neutral: 0.3, document: document) { value in
                document.changeErase(item.id, "Edge softness") { $0.feather = value }
            }
            Divider()
            Text("From \(Timecode.precise(item.span.start)) to \(Timecode.precise(item.span.end))").font(.system(size: 11, design: .monospaced))
            HStack(spacing: 6) {
                Button { document.changeErase(item.id, "Box timing") { $0.span = TimeSpan(min(document.playhead, $0.span.end - 0.3), $0.span.end) } } label: { Text("Start here").frame(maxWidth: .infinity) }
                Button { document.changeErase(item.id, "Box timing") { $0.span = TimeSpan($0.span.start, max(document.playhead, $0.span.start + 0.3)) } } label: { Text("End here").frame(maxWidth: .infinity) }
                Button { document.changeErase(item.id, "Box timing") { $0.span = TimeSpan(0, document.timeline.sourceDuration) } } label: { Text("Always") }
            }.controlSize(.small)
            Button { document.follow(item.id) } label: { Label("Follow it as it moves", systemImage: "scope").frame(maxWidth: .infinity) }
                .disabled(document.eraseProgress != nil).help("From the playhead onwards")
        }
    }

    private func hint(_ method: EraseItem.Method) -> String {
        switch method {
        case .fill: "Painted from what is around it."
        case .background: "Uses the moments where the spot is uncovered. For popups and things that move over a still screen."
        case .blur: "Hides it behind a blur."
        case .pixelate: "Hides it behind large squares."
        case .cover: "Covers it with one colour."
        }
    }
}

/// Drawing and dragging the boxes on the whole picture of the clip.
struct StudioEraseOverlay: View {
    @ObservedObject var document: StudioDocument
    @State private var drawing: CGRect?
    @State private var start: CGRect?

    var body: some View {
        GeometryReader { proxy in
            let video = fitted(in: proxy.size)
            ZStack(alignment: .topLeading) {
                Color.clear.contentShape(Rectangle()).gesture(draw(video)).accessibilityLabel("Draw a box to erase")
                ForEach(document.erases.filter { $0.span.contains(document.playhead) }) { item in box(item, video) }
                if let drawing {
                    Rectangle().stroke(Color(Theme.accent), style: StrokeStyle(lineWidth: 2, dash: [6, 4])).frame(width: drawing.width, height: drawing.height)
                        .offset(x: drawing.minX, y: drawing.minY).allowsHitTesting(false)
                }
            }
        }
    }

    private func fitted(in size: CGSize) -> CGRect {
        let shown = document.videoCanvasWhileErasing
        guard shown.width > 0, shown.height > 0 else { return CGRect(origin: .zero, size: size) }
        let scale = min(size.width / shown.width, size.height / shown.height)
        return CGRect(x: (size.width - shown.width * scale) / 2, y: (size.height - shown.height * scale) / 2, width: shown.width * scale, height: shown.height * scale)
    }

    private func box(_ item: EraseItem, _ video: CGRect) -> some View {
        let fraction = item.rect(at: document.playhead)
        let rect = CGRect(x: video.minX + fraction.minX * video.width, y: video.minY + fraction.minY * video.height, width: fraction.width * video.width, height: fraction.height * video.height)
        let picked = item.id == document.selectedErase
        return ZStack(alignment: .bottomTrailing) {
            Rectangle().fill(Color.white.opacity(0.001))
                .overlay(Rectangle().strokeBorder(picked ? Color(Theme.accent) : Color.white.opacity(0.7), style: StrokeStyle(lineWidth: picked ? 2 : 1, dash: [5, 3])))
                .gesture(drag(item, video, resize: false))
                .onTapGesture { document.selectedErase = item.id }
            if picked {
                Circle().fill(Color.white).overlay(Circle().strokeBorder(Color(Theme.accent), lineWidth: 2)).frame(width: 12, height: 12)
                    .frame(width: 26, height: 26).contentShape(Rectangle()).offset(x: 13, y: 13)
                    .gesture(drag(item, video, resize: true)).accessibilityLabel("Resize box")
            }
        }
        .frame(width: rect.width, height: rect.height).offset(x: rect.minX, y: rect.minY)
    }

    private func draw(_ video: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                let a = value.startLocation, b = value.location
                drawing = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y)).intersection(video)
            }
            .onEnded { _ in
                defer { drawing = nil }
                guard let drawing, drawing.width > 6, drawing.height > 6 else { return }
                document.addErase(CGRect(x: (drawing.minX - video.minX) / video.width, y: (drawing.minY - video.minY) / video.height,
                                         width: drawing.width / video.width, height: drawing.height / video.height))
            }
    }

    private func drag(_ item: EraseItem, _ video: CGRect, resize: Bool) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { value in
                if start == nil { start = item.rect(at: document.playhead); document.selectedErase = item.id; document.beginGesture() }
                guard let start else { return }
                let dx = value.translation.width / max(1, video.width), dy = value.translation.height / max(1, video.height)
                let next = resize ? CGRect(x: start.minX, y: start.minY, width: start.width + dx, height: start.height + dy)
                    : start.offsetBy(dx: dx, dy: dy)
                document.placeErase(item.id, next)
            }
            .onEnded { _ in start = nil; document.endGesture() }
    }
}
