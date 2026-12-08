import AppKit

/// A pen for the screen while recording. It is a see-through window over one display that lets every click through, until "Draw on screen"
/// is pressed: then the pointer becomes a pen, each stroke you draw shows at once and fades after a few seconds, and is handed over to be
/// kept with the recording, so Studio can show it (and change it) afterwards. The window is left out of the recording itself, so a stroke
/// is never drawn into the picture twice.
@MainActor
final class LiveDrawOverlay {
    private let panel: DrawPanel
    private let canvas: DrawView
    /// Called with a finished stroke: global screen points (origin top left) and the recording times it began and ended.
    var onStroke: (([CGPoint], Double, Double) -> Void)?
    /// The recording's own clock, nil while paused.
    var clock: () -> Double? = { nil }
    private(set) var isDrawing = false

    var windowID: CGWindowID { CGWindowID(panel.windowNumber) }

    init(screen: NSScreen) {
        panel = DrawPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        canvas = DrawView(frame: CGRect(origin: .zero, size: screen.frame.size))
        panel.level = .screenSaver
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = canvas
        canvas.owner = self
        panel.orderFrontRegardless()
    }

    func toggle() { isDrawing ? stopDrawing() : startDrawing() }

    func startDrawing() {
        isDrawing = true
        panel.ignoresMouseEvents = false
        panel.makeKeyAndOrderFront(nil)
        NSCursor.crosshair.push()
        canvas.showHint(true)
    }

    func stopDrawing() {
        guard isDrawing else { return }
        isDrawing = false
        panel.ignoresMouseEvents = true
        NSCursor.pop()
        canvas.showHint(false)
    }

    func close() {
        stopDrawing()
        canvas.stopFading()
        panel.orderOut(nil)
        panel.close()
    }

    fileprivate func finished(_ points: [CGPoint], from start: Double?, to end: Double?) {
        guard let start, let end, points.count >= 2 else { return }
        let primary = NSScreen.screens.first?.frame.height ?? panel.frame.height
        // Window points are measured from the bottom left of this display; the recording measures from the top left of the whole screen.
        let global = points.map { CGPoint(x: panel.frame.minX + $0.x, y: primary - (panel.frame.minY + $0.y)) }
        onStroke?(global, start, end)
    }

    fileprivate var drawingTime: Double? { clock() }
}

private final class DrawPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { (contentView as? DrawView)?.owner?.stopDrawing() }
}

@MainActor
private final class DrawView: NSView {
    weak var owner: LiveDrawOverlay?
    private struct Line { var points: [CGPoint]; var born: Date }
    private var lines: [Line] = []
    private var current: [CGPoint] = []
    private var startedAt: Double?
    private var timer: Timer?
    private var hint = false
    private static let lifetime: TimeInterval = 4, fade: TimeInterval = 1

    func showHint(_ on: Bool) { hint = on; needsDisplay = true }

    func stopFading() { timer?.invalidate(); timer = nil }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        current = [convert(event.locationInWindow, from: nil)]
        startedAt = owner?.drawingTime
    }

    override func mouseDragged(with event: NSEvent) {
        current.append(convert(event.locationInWindow, from: nil))
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        current.append(convert(event.locationInWindow, from: nil))
        if current.count >= 2 {
            lines.append(Line(points: current, born: Date()))
            owner?.finished(current, from: startedAt, to: owner?.drawingTime ?? startedAt)
            startFading()
        }
        current = []
        needsDisplay = true
    }

    override func keyDown(with event: NSEvent) { if event.keyCode == 53 { owner?.stopDrawing() } else { super.keyDown(with: event) } }

    /// Redraws a few times a second only while there is something on screen that is fading.
    private func startFading() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 20, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.lines.removeAll { Date().timeIntervalSince($0.born) > Self.lifetime + Self.fade }
                self.needsDisplay = true
                if self.lines.isEmpty { self.stopFading() }
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.setLineCap(.round); context.setLineJoin(.round); context.setLineWidth(5)
        func stroke(_ points: [CGPoint], alpha: CGFloat) {
            guard points.count >= 2 else { return }
            context.setStrokeColor(CGColor(red: 1, green: 0.23, blue: 0.19, alpha: alpha))
            context.addLines(between: points); context.strokePath()
        }
        for line in lines {
            let age = Date().timeIntervalSince(line.born)
            stroke(line.points, alpha: age < Self.lifetime ? 1 : max(0, 1 - (age - Self.lifetime) / Self.fade))
        }
        stroke(current, alpha: 1)
        if hint {
            let text = "Drawing: drag to draw. Press Esc or the Draw hotkey to stop" as NSString
            let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.white]
            let size = text.size(withAttributes: attributes)
            let box = CGRect(x: bounds.midX - size.width / 2 - 10, y: 18, width: size.width + 20, height: size.height + 10)
            NSColor.black.withAlphaComponent(0.7).setFill(); NSBezierPath(roundedRect: box, xRadius: 8, yRadius: 8).fill()
            text.draw(at: CGPoint(x: box.minX + 10, y: box.minY + 5), withAttributes: attributes)
        }
    }
}
