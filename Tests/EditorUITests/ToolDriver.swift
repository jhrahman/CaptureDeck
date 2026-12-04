import AppKit
import CoreModels
import EditorEngine
@testable import EditorUI

/// Drives the real editor the way a person does: real mouse and key events sent to the real canvas, through the real tool code.
@MainActor
final class ToolDriver {
    let doc: EditorDocument
    let vc: EditorViewController
    let window: NSWindow
    private var eventNumber = 1

    init(image: CapturedImage? = nil, size: CGSize = CGSize(width: 1100, height: 760)) {
        doc = EditorDocument(original: image ?? UXSnapshotTests.sampleImage(), title: "t")
        vc = EditorViewController(document: doc, settings: nil)
        vc.inspector.autoRedact.scansAutomatically = false
        window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.contentViewController = vc
        vc.view.frame = NSRect(origin: .zero, size: size)
        vc.view.layoutSubtreeIfNeeded()
        vc.viewDidLayout()
    }

    /// Back to a clean picture and the Select tool, so one driver can serve many checks.
    func reset() {
        while doc.canUndo { doc.undo() }
        doc.clearAnnotationSelection()
        vc.finishTextEditingForTests()
        vc.selectTool(id: "pointer")
    }

    var canvas: CanvasView { vc.canvasForTests }
    var tool: String { vc.activeToolID }
    var annotations: [Annotation] { doc.annotations }

    private func windowPoint(_ p: CGPoint) -> NSPoint { canvas.convert(NSPoint(x: p.x, y: p.y), to: nil) }

    private func event(_ type: NSEvent.EventType, _ p: CGPoint, flags: NSEvent.ModifierFlags = [], clicks: Int = 1) -> NSEvent {
        eventNumber += 1
        return NSEvent.mouseEvent(with: type, location: windowPoint(p), modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                  windowNumber: window.windowNumber, context: nil, eventNumber: eventNumber, clickCount: clicks, pressure: 1)!
    }

    func click(_ p: CGPoint, flags: NSEvent.ModifierFlags = [], clicks: Int = 1) {
        Keys.forced = flags; defer { Keys.forced = nil }
        canvas.mouseDown(with: event(.leftMouseDown, p, flags: flags, clicks: clicks))
        canvas.mouseUp(with: event(.leftMouseUp, p, flags: flags, clicks: clicks))
    }

    func drag(from a: CGPoint, to b: CGPoint, flags: NSEvent.ModifierFlags = [], steps: Int = 6) {
        Keys.forced = flags; defer { Keys.forced = nil }
        canvas.mouseDown(with: event(.leftMouseDown, a, flags: flags))
        for i in 1...steps {
            let t = CGFloat(i) / CGFloat(steps)
            canvas.mouseDragged(with: event(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t), flags: flags))
        }
        canvas.mouseUp(with: event(.leftMouseUp, b, flags: flags))
    }

    func path(_ points: [CGPoint]) {
        canvas.mouseDown(with: event(.leftMouseDown, points[0]))
        for p in points.dropFirst() { canvas.mouseDragged(with: event(.leftMouseDragged, p)) }
        canvas.mouseUp(with: event(.leftMouseUp, points.last!))
    }

    func hover(_ p: CGPoint) { canvas.handlePointerMoved(to: p) }

    func key(_ code: UInt16, chars: String = "", flags: NSEvent.ModifierFlags = []) {
        Keys.forced = flags; defer { Keys.forced = nil }
        let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                 characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
        canvas.keyDown(with: e)
    }
    func esc() { key(53) }
    func tab(_ t: EditorTab) { vc.selectTab(t) }
    func use(_ id: String) { vc.selectTool(id: id) }
    func type(_ text: String) {
        // The inline text editor is a text view in the canvas.
        if let field = canvas.subviews.compactMap({ $0 as? NSTextView }).first { field.string = text }
    }
    var inlineEditor: NSTextView? { canvas.subviews.compactMap { $0 as? NSTextView }.first }
}
