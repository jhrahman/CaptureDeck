import AppKit
import CoreModels

/// The real selection UI: a full-screen overlay on every display.
public struct RegionSelector: RegionSelecting {
    private let style: OverlayStyle
    private let options: @MainActor @Sendable () -> OverlayOptions

    public init(style: OverlayStyle = OverlayStyle(), options: @escaping @MainActor @Sendable () -> OverlayOptions = { OverlayOptions() }) {
        self.style = style
        self.options = options
    }

    public func selectRegion(on snapshots: [DisplaySnapshot], kind: RegionSelectionKind) async throws -> CaptureTarget {
        try await RegionSelectionSession(snapshots: snapshots, style: style, options: options, mode: .region(kind)).run()
    }

    public func pickTarget(on snapshots: [DisplaySnapshot], finder: any PickTargetFinder) async throws -> CaptureTarget {
        try await RegionSelectionSession(snapshots: snapshots, style: style, options: options, mode: .pick(finder)).run()
    }
}

private enum SessionMode {
    case region(RegionSelectionKind)
    case pick(any PickTargetFinder)
}

/// Borderless window that can take keyboard focus (needed for Esc / Return / Tab).
private final class OverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// Shows one overlay window per display and resolves once with the user's choice.
@MainActor
private final class RegionSelectionSession {
    private let snapshots: [DisplaySnapshot]
    private let style: OverlayStyle
    private let mode: SessionMode
    private let options: OverlayOptions
    private var windows: [OverlayWindow] = []
    private var views: [RegionOverlayView] = []
    private var continuation: CheckedContinuation<CaptureTarget, any Error>?

    init(snapshots: [DisplaySnapshot], style: OverlayStyle, options: @MainActor @Sendable () -> OverlayOptions, mode: SessionMode) {
        self.snapshots = snapshots
        self.style = style
        self.mode = mode
        self.options = options()
    }

    func run() async throws -> CaptureTarget {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            show()
        }
    }

    private func show() {
        for snapshot in snapshots {
            let window = OverlayWindow(contentRect: snapshot.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.level = .screenSaver
            window.isOpaque = true
            window.hasShadow = false
            window.isReleasedWhenClosed = false
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            window.setFrame(snapshot.frame, display: false)

            let size = snapshot.frame.size
            let backdrop = NSView(frame: CGRect(origin: .zero, size: size))
            backdrop.wantsLayer = true
            backdrop.layer?.contents = snapshot.image.cgImage
            backdrop.layer?.contentsGravity = .resize

            let overlay: RegionOverlayView
            switch mode {
            case .region(let kind):
                overlay = RegionOverlayView(frame: backdrop.bounds, snapshot: snapshot.image, style: style, options: options, kind: kind)
            case .pick(let finder):
                overlay = RegionOverlayView(frame: backdrop.bounds, snapshot: snapshot.image, style: style, options: options, finder: finder, globalOrigin: snapshot.globalBounds.origin)
                overlay.onPick = { [weak self] candidate in self?.finish(.success(Self.target(for: candidate, on: snapshot))) }
            }
            overlay.autoresizingMask = [.width, .height]
            if case .region = mode {
                let edges = Self.snapEdges(on: snapshot)
                overlay.setSnapEdges(x: edges.x, y: edges.y)
            }
            overlay.onClaim = { [weak self, weak overlay] in self?.lockOthers(except: overlay) }
            overlay.onRelease = { [weak self] in self?.unlockAll() }
            overlay.onFinishPolygon = { [weak self] points in self?.finish(.success(.polygon(points, display: snapshot.displayID))) }
            overlay.onFinish = { [weak self] rect in self?.finish(.success(.rect(rect, display: snapshot.displayID))) }
            overlay.onCancel = { [weak self] in self?.finish(.failure(CaptureError.cancelled)) }
            backdrop.addSubview(overlay)
            window.contentView = backdrop
            window.makeFirstResponder(overlay)

            windows.append(window)
            views.append(overlay)
        }

        NSApp.activate(ignoringOtherApps: true)
        let mouse = NSEvent.mouseLocation
        let keyIndex = snapshots.firstIndex { $0.frame.contains(mouse) } ?? 0
        for (index, window) in windows.enumerated() where index != keyIndex {
            window.orderFrontRegardless()
        }
        windows[keyIndex].makeKeyAndOrderFront(nil)
        // The pointer belongs to whichever app was active when the hotkey fired, so set ours now and again once the overlay
        // is really key (the first set can be overridden while the app is still activating).
        let cursor = views[keyIndex].captureCursor
        for window in windows { window.invalidateCursorRects(for: window.contentView ?? NSView()) }
        cursor.set()
        DispatchQueue.main.async { cursor.set() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { cursor.set() }
    }

    /// The edges of the screen and of the windows on it, in this display's points, for dragged edges to stick to.
    static func snapEdges(on snapshot: DisplaySnapshot) -> (x: [CGFloat], y: [CGFloat]) {
        let origin = snapshot.globalBounds.origin, size = snapshot.globalBounds.size
        var xs: Set<CGFloat> = [0, size.width], ys: Set<CGFloat> = [0, size.height]
        let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        for info in list.prefix(80) {
            guard (info[kCGWindowLayer as String] as? Int) == 0, (info[kCGWindowAlpha as String] as? Double ?? 1) > 0.05,
                  let dictionary = info[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: dictionary),
                  frame.width >= 40, frame.height >= 40 else { continue }
            let local = frame.offsetBy(dx: -origin.x, dy: -origin.y)
            for x in [local.minX, local.maxX] where x > 0 && x < size.width { xs.insert(x.rounded()) }
            for y in [local.minY, local.maxY] where y > 0 && y < size.height { ys.insert(y.rounded()) }
        }
        return (Array(xs), Array(ys))
    }

    /// Windows are captured as windows; elements become a rectangle in this display's points.
    private static func target(for candidate: PickCandidate, on snapshot: DisplaySnapshot) -> CaptureTarget {
        switch candidate.kind {
        case .window(let id):
            return .window(id)
        case .element:
            let local = candidate.rect
                .offsetBy(dx: -snapshot.globalBounds.minX, dy: -snapshot.globalBounds.minY)
                .intersection(CGRect(origin: .zero, size: snapshot.globalBounds.size))
            return .rect(local.isNull ? .zero : local, display: snapshot.displayID)
        }
    }

    private func lockOthers(except active: RegionOverlayView?) {
        for view in views { view.isLocked = (view !== active) }
    }

    private func unlockAll() {
        for view in views { view.isLocked = false }
    }

    private func finish(_ result: Result<CaptureTarget, any Error>) {
        guard let continuation else { return }  // resolve once
        self.continuation = nil
        for view in views { view.onClaim = nil; view.onRelease = nil; view.onFinish = nil; view.onCancel = nil; view.onPick = nil; view.onFinishPolygon = nil }
        for window in windows { window.orderOut(nil) }
        windows.removeAll()
        views.removeAll()
        NSCursor.arrow.set()
        NSApp.hide(nil)  // hand focus back to the previously active app
        continuation.resume(with: result)
    }
}
