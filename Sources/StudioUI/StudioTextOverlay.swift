import DesignSystem
import EditorEngine
import StudioEngine
import SwiftUI

/// Boxes around the text and pictures on the preview: drag to move (it snaps to the middle and thirds), drag the corner to resize,
/// double-click to type.
struct StudioTextOverlay: View {
    @ObservedObject var document: StudioDocument
    @State private var start: (x: Double, y: Double, size: Double)?
    @State private var guides: (x: Double?, y: Double?) = (nil, nil)

    var body: some View {
        GeometryReader { proxy in
            let area = pictureArea(in: proxy.size)
            let view = document.zoomTrack.view(at: document.playhead)
            ZStack(alignment: .topLeading) {
                Color.clear.contentShape(Rectangle()).onTapGesture { document.selectedLabel = nil; document.editingLabel = nil }
                safeArea(area)
                if let x = guides.x { Rectangle().fill(Color(Theme.accent)).frame(width: 1, height: area.height).offset(x: area.minX + area.width * x, y: area.minY).allowsHitTesting(false) }
                if let y = guides.y { Rectangle().fill(Color(Theme.accent)).frame(width: area.width, height: 1).offset(x: area.minX, y: area.minY + area.height * y).allowsHitTesting(false) }
                ForEach(shown) { item in box(item, area: area, view: view) }
            }
        }
    }

    /// What is on screen at the playhead and can be moved.
    private var shown: [StudioAnnotation] { document.annotations.filter { $0.kind != .stroke && $0.span.contains(document.playhead) } }

    /// Where the video's own picture is inside the preview: fitted into the view, and inside the background if there is one.
    private func pictureArea(in size: CGSize) -> CGRect {
        let video = document.videoSize
        guard video.width > 0, video.height > 0 else { return CGRect(origin: .zero, size: size) }
        var whole = video, inside = CGRect(origin: .zero, size: video)
        if let style = document.framing, !style.isPlain {
            (whole, inside) = document.stageLayout(style)
        }
        let scale = min(size.width / whole.width, size.height / whole.height)
        let left = (size.width - whole.width * scale) / 2, top = (size.height - whole.height * scale) / 2
        return CGRect(x: left + inside.minX * scale, y: top + inside.minY * scale, width: inside.width * scale, height: inside.height * scale)
    }

    /// For upright videos, where phone apps put their own buttons and words.
    @ViewBuilder private func safeArea(_ area: CGRect) -> some View {
        if area.height > area.width * 1.6 {
            Rectangle().stroke(Color.white.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                .frame(width: area.width * 0.88, height: area.height * 0.68)
                .offset(x: area.minX + area.width * 0.06, y: area.minY + area.height * 0.12)
                .allowsHitTesting(false)
        }
    }

    private func box(_ item: StudioAnnotation, area: CGRect, view: ZoomView) -> some View {
        let picked = item.id == document.selectedLabel
        let bounds = item.frame(on: document.videoSize) ?? CGRect(x: item.x - 0.05, y: item.y - 0.05, width: 0.1, height: 0.1)
        let corner = view.map(x: bounds.minX, y: bounds.minY)
        let rect = CGRect(x: area.minX + area.width * corner.x, y: area.minY + area.height * corner.y,
                          width: max(24, area.width * bounds.width * view.scale), height: max(20, area.height * bounds.height * view.scale))
        return ZStack(alignment: .bottomTrailing) {
            Rectangle().fill(Color.white.opacity(0.001))
                .overlay(Rectangle().strokeBorder(picked ? Color(Theme.accent) : Color.white.opacity(0.5), style: StrokeStyle(lineWidth: picked ? 2 : 1, dash: picked ? [] : [4, 3])))
                .onTapGesture(count: 2) { document.selectedLabel = item.id; if item.kind == .text { document.editingLabel = item.id } }
                .onTapGesture { document.selectedLabel = item.id }
                .gesture(move(item, area: area, view: view))
                .accessibilityLabel("\(item.kind.title): \(item.text)")
            if picked {
                Circle().fill(Color.white).overlay(Circle().strokeBorder(Color(Theme.accent), lineWidth: 2))
                    .frame(width: 14, height: 14).frame(width: 28, height: 28).contentShape(Rectangle())
                    .offset(x: 14, y: 14)
                    .gesture(resize(item, width: rect.width))
                    .accessibilityLabel("Resize")
            }
            if document.editingLabel == item.id {
                InlineEditor(text: item.text) { value in
                    if let value, !value.isEmpty { document.changeLabel(item.id, "Text") { $0.text = value } }
                    document.editingLabel = nil
                }
                .frame(width: max(rect.width, 220))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: rect.width, height: rect.height)
        .offset(x: rect.minX, y: rect.minY)
    }

    private func move(_ item: StudioAnnotation, area: CGRect, view: ZoomView) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { value in
                if start == nil { start = (item.x, item.y, item.size); document.selectedLabel = item.id; document.beginGesture() }
                guard let start else { return }
                let x = start.x + value.translation.width / max(1, area.width) / view.scale
                let y = start.y + value.translation.height / max(1, area.height) / view.scale
                let snappedX = snap(x, within: 8 / max(1, area.width)), snappedY = snap(y, within: 8 / max(1, area.height))
                guides = (snappedX.guide, snappedY.guide)
                document.changeLabel(item.id, "Move") { $0.x = snappedX.value; $0.y = snappedY.value }
            }
            .onEnded { _ in start = nil; guides = (nil, nil); document.endGesture() }
    }

    private func resize(_ item: StudioAnnotation, width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { value in
                if start == nil { start = (item.x, item.y, item.size); document.beginGesture() }
                guard let start else { return }
                let grow = 1 + (value.translation.width + value.translation.height) / max(60, width)
                document.changeLabel(item.id, "Resize") { $0.size = start.size * max(0.2, grow) }
            }
            .onEnded { _ in start = nil; document.endGesture() }
    }

    private func snap(_ value: Double, within reach: Double) -> (value: Double, guide: Double?) {
        for line in [0.5, 1.0 / 3, 2.0 / 3] where abs(value - line) < reach { return (line, line) }
        return (value, nil)
    }
}

/// The text being typed over its place on the preview.
private struct InlineEditor: View {
    let text: String
    let done: (String?) -> Void
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("Text", text: $draft, axis: .vertical)
            .textFieldStyle(.roundedBorder).focused($focused)
            .onSubmit { done(draft) }
            .onExitCommand { done(nil) }
            .onAppear { draft = text; focused = true }
            .onChange(of: focused) { if !$0 { done(draft) } }
    }
}
