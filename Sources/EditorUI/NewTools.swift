import AppKit
import CoreModels
import EditorEngine

// MARK: - Measure

/// A ruler: drag between two points to read the distance, in pixels or in the units the picture was calibrated to.
/// "Set scale…" turns the next stroke into a calibration instead: it measures something of known size.
@MainActor
final class MeasureTool: EditorTool {
    let descriptor = EditorToolRegistry.measure
    /// The next stroke sets the scale instead of adding a measurement.
    var calibrating = false
    private var start: CGPoint?
    private var current = CGPoint.zero
    private var style = AnnotationStyle.default
    private var scale = MeasurementScale.pixels
    private var snap = false

    var previewAnnotations: [Annotation] {
        guard let start else { return [] }
        let end = ShapeDragTool.end(start, current, snap: snap)
        return [Annotation(shape: MeasureShape(start: start, end: end, scale: calibrating ? .pixels : scale), style: style)]
    }

    func cursor(at point: CGPoint, context: ToolContext) -> NSCursor { .crosshair }

    func mouseDown(at point: CGPoint, context: ToolContext) {
        start = point
        current = point
        style = context.style
        scale = context.document.measurementScale
        snap = Keys.current.contains(.shift)
    }

    func mouseDragged(to point: CGPoint, context: ToolContext) {
        guard start != nil else { return }
        current = point
        snap = Keys.current.contains(.shift)
    }

    func mouseUp(at point: CGPoint, context: ToolContext) {
        defer { start = nil }
        guard let start else { return }
        let end = ShapeDragTool.end(start, point, snap: Keys.current.contains(.shift))
        let shape = MeasureShape(start: start, end: end, scale: scale)
        guard shape.pixelLength >= 3 else { return }                    // a stray click measures nothing
        if calibrating {
            calibrating = false
            context.host?.calibrationMeasured(pixels: shape.pixelLength)
            return
        }
        context.document.addAnnotation(Annotation(shape: shape, style: style))
    }

    func keyDown(_ event: NSEvent, context: ToolContext) -> Bool {
        guard event.keyCode == 53 else { return false }
        if start != nil { start = nil; return true }
        if calibrating { calibrating = false; return true }
        return dismissSelection(context.document)
    }

    func deactivate() { start = nil; calibrating = false }
}

// MARK: - Stamp

/// Click to place the stamp chosen in the inspector; drag to size it as it is placed.
@MainActor
final class StampTool: OverlayTool {
    let descriptor = EditorToolRegistry.stamp
    var overlayChanged: (() -> Void)?
    /// Where the pointer is, so a faint copy of the stamp shows where a click would put it.
    private var hover: CGPoint?
    private var hoverStyle = AnnotationStyle.default
    private var hoverContent = StampContent.symbol("check")

    var overlayRect: CGRect? {
        guard let hover else { return nil }
        let side = CGFloat(hoverStyle.fontSize)
        return CGRect(x: hover.x - side / 2, y: hover.y - side / 2, width: side, height: side).insetBy(dx: -8, dy: -8)
    }

    func pointerMoved(to point: CGPoint, context: ToolContext) -> Bool {
        hover = point
        hoverStyle = context.style
        hoverContent = context.host?.currentStamp ?? .symbol("check")
        return true
    }

    func drawOverlay(in context: CGContext, unit: CGFloat) {
        guard let hover, start == nil else { return }
        let side = CGFloat(hoverStyle.fontSize)
        var ghost = hoverStyle
        ghost.opacity = min(ghost.opacity, 0.5)
        AnnotationRenderer.draw([Annotation(shape: StampShape(rect: CGRect(x: hover.x - side / 2, y: hover.y - side / 2, width: side, height: side), content: hoverContent), style: ghost)], in: context)
    }

    private var start: CGPoint?
    private var current = CGPoint.zero
    private var style = AnnotationStyle.default
    private var content = StampContent.symbol("check")

    private func rect(from a: CGPoint, to b: CGPoint, defaultSide: CGFloat) -> CGRect {
        let side = max(abs(b.x - a.x), abs(b.y - a.y))
        if side < 6 { return CGRect(x: a.x - defaultSide / 2, y: a.y - defaultSide / 2, width: defaultSide, height: defaultSide) }
        // Dragged: a square from the first corner, towards where the pointer went.
        return CGRect(x: b.x >= a.x ? a.x : a.x - side, y: b.y >= a.y ? a.y : a.y - side, width: side, height: side)
    }

    var previewAnnotations: [Annotation] {
        guard let start else { return [] }
        return [Annotation(shape: StampShape(rect: rect(from: start, to: current, defaultSide: CGFloat(style.fontSize)), content: content), style: style)]
    }

    func cursor(at point: CGPoint, context: ToolContext) -> NSCursor { .crosshair }

    func mouseDown(at point: CGPoint, context: ToolContext) {
        start = point
        current = point
        style = context.style
        content = context.host?.currentStamp ?? .symbol("check")
    }

    func mouseDragged(to point: CGPoint, context: ToolContext) { if start != nil { current = point } }

    func mouseUp(at point: CGPoint, context: ToolContext) {
        defer { start = nil }
        guard let start else { return }
        let box = rect(from: start, to: point, defaultSide: CGFloat(style.fontSize))
        context.document.addAnnotation(Annotation(shape: StampShape(rect: box, content: content), style: style))
    }

    func keyDown(_ event: NSEvent, context: ToolContext) -> Bool {
        guard event.keyCode == 53 else { return false }
        if start != nil { start = nil; return true }
        return dismissSelection(context.document)
    }

    func deactivate() { start = nil; hover = nil }
}

// MARK: - Panel tools (Adjust, Remove Background)

/// A tool whose work happens in the inspector. On the picture it behaves like the Select tool, so objects can still be picked.
@MainActor
final class PanelTool: EditorTool {
    let descriptor: EditorToolDescriptor
    private let pointer = PointerTool()

    init(_ descriptor: EditorToolDescriptor) { self.descriptor = descriptor }

    var previewAnnotations: [Annotation] { pointer.previewAnnotations }
    func cursor(at point: CGPoint, context: ToolContext) -> NSCursor { pointer.cursor(at: point, context: context) }
    func mouseDown(at point: CGPoint, context: ToolContext) { pointer.mouseDown(at: point, context: context) }
    func mouseDragged(to point: CGPoint, context: ToolContext) { pointer.mouseDragged(to: point, context: context) }
    func mouseUp(at point: CGPoint, context: ToolContext) { pointer.mouseUp(at: point, context: context) }
    func keyDown(_ event: NSEvent, context: ToolContext) -> Bool { pointer.keyDown(event, context: context) }
    func deactivate() { pointer.deactivate() }
}

// MARK: - Remove background

/// While a cut-out is being refined, dragging on the picture paints Keep or Erase into the mask (Option swaps the two). Otherwise it
/// behaves like Select.
@MainActor
final class CutoutTool: EditorTool {
    let descriptor = EditorToolRegistry.removeBackground
    var model: RemoveBackgroundModel?
    private let pointer = PointerTool()
    private var painting = false
    private var last = CGPoint.zero

    private var editing: Bool { model?.isEditing == true }
    var previewAnnotations: [Annotation] { editing ? [] : pointer.previewAnnotations }

    func cursor(at point: CGPoint, context: ToolContext) -> NSCursor {
        guard editing, let model else { return pointer.cursor(at: point, context: context) }
        return BrushCursor.cursor(diameter: CGFloat(model.brushSize) * context.zoom / (NSScreen.main?.backingScaleFactor ?? 2))
    }

    func mouseDown(at point: CGPoint, context: ToolContext) {
        guard editing else { pointer.mouseDown(at: point, context: context); return }
        painting = true
        last = point
        model?.paint(from: point, to: point, invert: Keys.current.contains(.option))
    }

    func mouseDragged(to point: CGPoint, context: ToolContext) {
        guard painting else { if !editing { pointer.mouseDragged(to: point, context: context) }; return }
        model?.paint(from: last, to: point, invert: Keys.current.contains(.option))
        last = point
    }

    func mouseUp(at point: CGPoint, context: ToolContext) {
        if painting { painting = false; model?.endStroke() } else if !editing { pointer.mouseUp(at: point, context: context) }
    }

    func keyDown(_ event: NSEvent, context: ToolContext) -> Bool {
        if event.keyCode == 53, editing { model?.cancel(); return true }
        return pointer.keyDown(event, context: context)
    }

    func deactivate() { pointer.deactivate(); painting = false; if editing, model?.isPicking != true { model?.cancel() } }
}

// MARK: - Auto-redact

/// Shows what Auto-redact found, outlined on the picture. Click a box to include it or leave it out; the panel on the right hides
/// what is checked. Anywhere else the tool behaves like Select.
@MainActor
final class AutoRedactTool: OverlayTool {
    let descriptor = EditorToolRegistry.autoRedact
    var overlayChanged: (() -> Void)?
    /// Set by the editor: the findings and their checked state.
    var model: AutoRedactModel?
    private let pointer = PointerTool()
    private var pressedFinding: UUID?
    private var movedWhilePressed = false

    var statusText: String {
        switch model?.phase {
        case .scanning?: "Looking for private details…"
        case .done?: model?.visible.isEmpty == true ? "Nothing private found" : "\(model?.visible.count ?? 0) found"
        default: ""
        }
    }

    func prepare(context: ToolContext) { model?.scanIfNeeded() }

    var previewAnnotations: [Annotation] { pointer.previewAnnotations }

    func cursor(at point: CGPoint, context: ToolContext) -> NSCursor {
        model?.finding(at: point, slop: context.imagePixels(forScreenPoints: 2)) != nil ? .pointingHand : pointer.cursor(at: point, context: context)
    }

    func pointerMoved(to point: CGPoint, context: ToolContext) -> Bool {
        let now = model?.finding(at: point, slop: context.imagePixels(forScreenPoints: 2))?.id
        guard now != model?.hovered else { return false }
        model?.hovered = now
        return true
    }

    func mouseDown(at point: CGPoint, context: ToolContext) {
        prepare(context: context)
        movedWhilePressed = false
        if let hit = model?.finding(at: point, slop: context.imagePixels(forScreenPoints: 2)) {
            pressedFinding = hit.id
        } else {
            pressedFinding = nil
            pointer.mouseDown(at: point, context: context)
        }
    }

    func mouseDragged(to point: CGPoint, context: ToolContext) {
        if pressedFinding == nil { pointer.mouseDragged(to: point, context: context) } else { movedWhilePressed = true }
    }

    func mouseUp(at point: CGPoint, context: ToolContext) {
        if let id = pressedFinding {
            pressedFinding = nil
            if let finding = model?.findings.first(where: { $0.id == id }) { model?.toggle(finding) }
            overlayChanged?()
        } else {
            pointer.mouseUp(at: point, context: context)
        }
    }

    func keyDown(_ event: NSEvent, context: ToolContext) -> Bool {
        // Return hides what is checked, like pressing the button.
        if event.keyCode == 36 || event.keyCode == 76, let model, !model.checked.isEmpty { model.hideChecked(); return true }
        return pointer.keyDown(event, context: context)
    }
    func deactivate() { pointer.deactivate(); pressedFinding = nil; model?.hovered = nil }

    func drawOverlay(in context: CGContext, unit: CGFloat) {
        guard let model else { return }
        context.saveGState()
        for finding in model.visible {
            let colour = AutoRedactModel.colour(for: finding.category)
            let on = model.isChecked(finding), hot = model.hovered == finding.id
            for rect in finding.rects {
                let box = rect.insetBy(dx: -3 * unit, dy: -2 * unit)
                let path = CGPath(roundedRect: box, cornerWidth: 4 * unit, cornerHeight: 4 * unit, transform: nil)
                if on {
                    context.setFillColor(colour.withAlphaComponent(hot ? 0.34 : 0.2).cgColor)
                    context.addPath(path); context.fillPath()
                }
                context.setStrokeColor(colour.cgColor)
                context.setLineWidth((on ? 2 : 1.5) * unit)
                context.setLineDash(phase: 0, lengths: on ? [] : [4 * unit, 3 * unit])
                context.addPath(path); context.strokePath()
            }
        }
        context.restoreGState()
    }
}

// MARK: - Beautify preview

/// The finished picture, fitted to the space, shown instead of the canvas on the Beautify tab. It is only a preview: what you see
/// is what Copy and Save will produce. It draws the picture itself and reports no size of its own, so a large picture can never push
/// the window bigger.
final class BeautifyPreviewView: NSView {
    private var image: CGImage?

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric) }
    override var isFlipped: Bool { true }

    func show(_ image: CGImage) {
        self.image = image
        needsDisplay = true
    }

    /// Lets go of the picture (the Beautify tab was left), so a big preview is not kept in memory for nothing.
    func clear() {
        image = nil
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let image, let context = NSGraphicsContext.current?.cgContext else { return }
        let area = bounds.insetBy(dx: 32, dy: 28).offsetBy(dx: 0, dy: -12)
        guard area.width > 20, area.height > 20 else { return }
        let size = CGSize(width: image.width, height: image.height)
        let scale = min(area.width / size.width, area.height / size.height, 1)
        let fitted = CGSize(width: size.width * scale, height: size.height * scale)
        let target = CGRect(x: area.midX - fitted.width / 2, y: area.midY - fitted.height / 2, width: fitted.width, height: fitted.height)
        context.saveGState()
        context.interpolationQuality = .high
        context.translateBy(x: target.minX, y: target.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: target.size))
        context.restoreGState()
    }
}
