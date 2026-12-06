import CoreGraphics

/// Pure state machine for dragging out a rectangle on one display.
/// Coordinates are display points with the origin at the top-left (the overlay view is flipped).
struct RegionSelectionModel {
    enum Phase: Equatable { case idle, dragging, adjusting }

    /// What a press on the selection grabs: a corner or side to resize, or the inside to move it.
    enum Handle: Equatable { case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left, inside }

    /// Edges (in display points) that a dragged edge sticks to when it comes close: the edges of windows and of the screen.
    var snapX: [CGFloat] = []
    var snapY: [CGFloat] = []
    static let snapDistance: CGFloat = 6
    static let smallest: CGFloat = 4
    private var adjustRect = CGRect.zero
    private var grab: (handle: Handle, start: CGPoint, original: CGRect)?

    let bounds: CGRect
    private(set) var phase: Phase = .idle
    private var fixed = CGPoint.zero    // the corner that stays put
    private var moving = CGPoint.zero   // the corner that follows the mouse
    private var offset = CGPoint.zero   // arrow-key nudges applied on top of the mouse position

    init(bounds: CGRect) { self.bounds = bounds }

    /// The rectangle currently being dragged, if any.
    var selection: CGRect? {
        if phase == .adjusting { return adjustRect }
        guard phase == .dragging else { return nil }
        return CGRect(x: min(fixed.x, moving.x), y: min(fixed.y, moving.y),
                      width: abs(fixed.x - moving.x), height: abs(fixed.y - moving.y))
    }

    mutating func begin(at point: CGPoint) {
        phase = .dragging
        fixed = clamp(point)
        moving = fixed
        offset = .zero
    }

    mutating func drag(to point: CGPoint) {
        guard phase == .dragging else { return }
        moving = clamp(snapped(CGPoint(x: point.x + offset.x, y: point.y + offset.y)))
    }

    /// `point` pulled onto the nearest snap edge in each direction, if one is close enough.
    func snapped(_ point: CGPoint) -> CGPoint {
        func pull(_ value: CGFloat, _ edges: [CGFloat]) -> CGFloat {
            guard let near = edges.min(by: { abs($0 - value) < abs($1 - value) }), abs(near - value) <= Self.snapDistance else { return value }
            return near
        }
        return CGPoint(x: pull(point.x, snapX), y: pull(point.y, snapY))
    }

    // MARK: Adjusting a finished selection

    /// Mouse released: keep the rectangle so it can be moved, resized or typed in, instead of finishing. False if it is too small.
    mutating func endToAdjust(at point: CGPoint) -> Bool {
        guard phase == .dragging else { return false }
        drag(to: point)
        guard let rect = selection?.integral.intersection(bounds), !rect.isNull, rect.width >= Self.smallest, rect.height >= Self.smallest else { phase = .idle; return false }
        adjustRect = rect
        phase = .adjusting
        return true
    }

    /// Brings a rectangle back (the last one used) for adjusting.
    mutating func restore(_ rect: CGRect) {
        let clipped = rect.integral.intersection(bounds)
        guard !clipped.isNull, clipped.width >= Self.smallest, clipped.height >= Self.smallest else { return }
        adjustRect = clipped
        phase = .adjusting
    }

    /// Which handle is under `point`, if any. Corners and sides win over the inside; a thin selection still has reachable handles.
    func handle(at point: CGPoint, tolerance: CGFloat = 7) -> Handle? {
        guard phase == .adjusting else { return nil }
        let r = adjustRect
        let nearLeft = abs(point.x - r.minX) <= tolerance, nearRight = abs(point.x - r.maxX) <= tolerance
        let nearTop = abs(point.y - r.minY) <= tolerance, nearBottom = abs(point.y - r.maxY) <= tolerance
        let withinX = point.x >= r.minX - tolerance && point.x <= r.maxX + tolerance, withinY = point.y >= r.minY - tolerance && point.y <= r.maxY + tolerance
        switch (nearLeft, nearRight, nearTop, nearBottom) {
        case (true, _, true, _): return .topLeft
        case (_, true, true, _): return .topRight
        case (true, _, _, true): return .bottomLeft
        case (_, true, _, true): return .bottomRight
        case (true, _, _, _) where withinY: return .left
        case (_, true, _, _) where withinY: return .right
        case (_, _, true, _) where withinX: return .top
        case (_, _, _, true) where withinX: return .bottom
        default: return r.contains(point) ? .inside : nil
        }
    }

    mutating func startAdjust(_ handle: Handle, at point: CGPoint) { grab = (handle, point, adjustRect) }

    /// Moves or resizes while the mouse is held. Edges snap, nothing leaves the screen, and the rectangle never gets smaller than a few points.
    mutating func adjust(to point: CGPoint) {
        guard phase == .adjusting, let grab else { return }
        let o = grab.original
        let dx = point.x - grab.start.x, dy = point.y - grab.start.y
        var left = o.minX, right = o.maxX, top = o.minY, bottom = o.maxY
        func snapX(_ v: CGFloat) -> CGFloat { snapped(CGPoint(x: v, y: 0)).x }
        func snapY(_ v: CGFloat) -> CGFloat { snapped(CGPoint(x: 0, y: v)).y }
        switch grab.handle {
        case .inside:
            // Moving keeps the size; whichever edge is nearer a snap edge wins.
            var nx = o.minX + dx, ny = o.minY + dy
            let sx = snapX(nx), sxr = snapX(nx + o.width) - o.width
            if sx != nx { nx = sx } else if sxr != nx { nx = sxr }
            let sy = snapY(ny), syb = snapY(ny + o.height) - o.height
            if sy != ny { ny = sy } else if syb != ny { ny = syb }
            nx = min(max(nx, bounds.minX), bounds.maxX - o.width); ny = min(max(ny, bounds.minY), bounds.maxY - o.height)
            adjustRect = CGRect(x: nx.rounded(), y: ny.rounded(), width: o.width, height: o.height)
            return
        case .topLeft: left = snapX(o.minX + dx); top = snapY(o.minY + dy)
        case .top: top = snapY(o.minY + dy)
        case .topRight: right = snapX(o.maxX + dx); top = snapY(o.minY + dy)
        case .right: right = snapX(o.maxX + dx)
        case .bottomRight: right = snapX(o.maxX + dx); bottom = snapY(o.maxY + dy)
        case .bottom: bottom = snapY(o.maxY + dy)
        case .bottomLeft: left = snapX(o.minX + dx); bottom = snapY(o.maxY + dy)
        case .left: left = snapX(o.minX + dx)
        }
        // Only the edges being dragged move; each stops a few points short of the edge it faces, and at the screen's edge.
        let moves = grab.handle
        if [.topLeft, .left, .bottomLeft].contains(moves) { left = min(max(left, bounds.minX), o.maxX - Self.smallest) } else { left = o.minX }
        if [.topRight, .right, .bottomRight].contains(moves) { right = max(min(right, bounds.maxX), o.minX + Self.smallest) } else { right = o.maxX }
        if [.topLeft, .top, .topRight].contains(moves) { top = min(max(top, bounds.minY), o.maxY - Self.smallest) } else { top = o.minY }
        if [.bottomLeft, .bottom, .bottomRight].contains(moves) { bottom = max(min(bottom, bounds.maxY), o.minY + Self.smallest) } else { bottom = o.maxY }
        adjustRect = CGRect(x: left.rounded(), y: top.rounded(), width: (right - left).rounded(), height: (bottom - top).rounded())
    }

    mutating func endAdjust() { grab = nil }

    /// A size typed into the fields: the top-left corner stays, and the rectangle is kept inside the screen.
    mutating func setSize(width: CGFloat, height: CGFloat) {
        guard phase == .adjusting else { return }
        let w = min(max(width, Self.smallest), bounds.width), h = min(max(height, Self.smallest), bounds.height)
        let x = min(adjustRect.minX, bounds.maxX - w), y = min(adjustRect.minY, bounds.maxY - h)
        adjustRect = CGRect(x: max(x, bounds.minX), y: max(y, bounds.minY), width: w.rounded(), height: h.rounded())
    }

    /// Arrow keys on an adjusted selection move all of it.
    mutating func move(dx: CGFloat, dy: CGFloat) {
        guard phase == .adjusting else { return }
        adjustRect.origin.x = min(max(adjustRect.minX + dx, bounds.minX), bounds.maxX - adjustRect.width)
        adjustRect.origin.y = min(max(adjustRect.minY + dy, bounds.minY), bounds.maxY - adjustRect.height)
    }

    /// Tab: make the opposite corner the one that follows the mouse.
    mutating func switchCorner() {
        guard phase == .dragging else { return }
        swap(&fixed, &moving)
        offset = .zero
    }

    /// Arrow keys: move the active corner by whole points.
    mutating func nudge(dx: CGFloat, dy: CGFloat) {
        guard phase == .dragging else { return }
        offset.x += dx
        offset.y += dy
        moving = clamp(CGPoint(x: moving.x + dx, y: moving.y + dy))
    }

    /// Mouse released. Returns the final whole-point rectangle, or nil if it is empty.
    mutating func end(at point: CGPoint) -> CGRect? {
        guard phase == .dragging else { return nil }
        drag(to: point)
        return finish()
    }

    /// Return key: accept the rectangle as it is now.
    mutating func confirm() -> CGRect? {
        if phase == .adjusting { phase = .idle; grab = nil; return adjustRect }
        guard phase == .dragging else { return nil }
        return finish()
    }

    mutating func reset() { phase = .idle; grab = nil }

    private mutating func finish() -> CGRect? {
        let rect = selection?.integral.intersection(bounds)
        phase = .idle
        guard let rect, !rect.isNull, rect.width >= 1, rect.height >= 1 else { return nil }
        return rect
    }

    private func clamp(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(max(p.x, bounds.minX), bounds.maxX), y: min(max(p.y, bounds.minY), bounds.maxY))
    }
}
