import CoreGraphics
import Foundation

/// A line or arrow through three or more points, drawn as one smooth curve. A straight `LineShape` becomes one when the user adds a point to it.
public struct CurvedLineShape: AnnotationShape, Codable, Equatable {
    public static let typeID = "curve"
    public var points: [CGPoint]

    /// At least two points are kept, so it is always drawable.
    public init(points: [CGPoint]) {
        self.points = points.count >= 2 ? points : (points + [points.first ?? .zero, points.first ?? .zero]).prefix(2).map { $0 }
    }

    public init(line: LineShape, adding point: CGPoint) {
        self.init(points: Self.insert(point, into: [line.start, line.end]))
    }

    /// Curve segments through the points (Catmull-Rom as cubic Béziers): start, two control points, end.
    var segments: [(CGPoint, CGPoint, CGPoint, CGPoint)] {
        (0..<(points.count - 1)).map { i in
            let p0 = i > 0 ? points[i - 1] : points[i]
            let p1 = points[i], p2 = points[i + 1]
            let p3 = i + 2 < points.count ? points[i + 2] : points[i + 1]
            let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
            let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
            return (p1, c1, c2, p2)
        }
    }

    private static func bezier(_ s: (CGPoint, CGPoint, CGPoint, CGPoint), _ t: CGFloat) -> CGPoint {
        let u = 1 - t
        let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
        return CGPoint(x: a * s.0.x + b * s.1.x + c * s.2.x + d * s.3.x, y: a * s.0.y + b * s.1.y + c * s.2.y + d * s.3.y)
    }

    /// The curve as short straight pieces (for hit-testing and bounds).
    func flattened(steps: Int = 16) -> [CGPoint] {
        var result = [points[0]]
        for segment in segments { for k in 1...steps { result.append(Self.bezier(segment, CGFloat(k) / CGFloat(steps))) } }
        return result
    }

    public var geometryBounds: CGRect { boundingRect(of: flattened(steps: 8)) }
    public var extraHandles: [CGPoint] { points }
    public var handlesReplaceBounds: Bool { true }

    public func movingHandle(_ index: Int, to point: CGPoint) -> any AnnotationShape {
        guard points.indices.contains(index) else { return self }
        var moved = points
        moved[index] = point
        return CurvedLineShape(points: moved)
    }

    public func draw(in context: CGContext, style: AnnotationStyle) {
        guard style.strokeColor.alpha > 0 else { return }
        context.applyStroke(style)
        context.move(to: points[0])
        for segment in segments { context.addCurve(to: segment.3, control1: segment.1, control2: segment.2) }
        context.strokePath()
        // The heads follow the curve's direction at each end.
        let segs = segments
        if let last = segs.last { LineShape.drawHead(at: last.3, from: Self.tailPoint(tip: last.3, controls: [last.2, last.1, last.0]), kind: style.endHead, in: context, style: style) }
        if let first = segs.first { LineShape.drawHead(at: first.0, from: Self.tailPoint(tip: first.0, controls: [first.1, first.2, first.3]), kind: style.startHead, in: context, style: style) }
    }

    /// A point behind the tip that gives the direction the curve arrives with: the nearest control point that is not on the tip.
    private static func tailPoint(tip: CGPoint, controls: [CGPoint]) -> CGPoint {
        controls.first { hypot($0.x - tip.x, $0.y - tip.y) > 0.5 } ?? CGPoint(x: tip.x - 1, y: tip.y)
    }

    public func hitTest(_ point: CGPoint, style: AnnotationStyle, tolerance: CGFloat) -> Bool {
        var reach = tolerance + CGFloat(style.lineWidth) / 2
        if style.endHead != .none || style.startHead != .none { reach = max(reach, LineShape.headLength(for: style) / 3) }
        return distanceToCurve(from: point) <= reach
    }

    func distanceToCurve(from point: CGPoint) -> CGFloat {
        let flat = flattened()
        return (1..<flat.count).map { distance(from: point, toSegment: flat[$0 - 1], flat[$0]) }.min() ?? .infinity
    }

    public func applying(_ transform: CGAffineTransform) -> any AnnotationShape {
        CurvedLineShape(points: points.map { p in let q = p.applying(transform); return CGPoint(x: (q.x * 1000).rounded() / 1000, y: (q.y * 1000).rounded() / 1000) })
    }

    public func payload() throws -> Data { try AnnotationJSON.encode(self) }

    // MARK: Editing the points

    /// Where a new point goes in the list: after the point that starts the nearest piece of the curve.
    private static func insert(_ point: CGPoint, into points: [CGPoint]) -> [CGPoint] {
        let curve = CurvedLineShape(points: points)
        let steps = 16
        var best = (distance: CGFloat.infinity, segment: 0)
        for (index, segment) in curve.segments.enumerated() {
            var previous = segment.0
            for k in 1...steps {
                let next = bezier(segment, CGFloat(k) / CGFloat(steps))
                let d = distance(from: point, toSegment: previous, next)
                if d < best.distance { best = (d, index) }
                previous = next
            }
        }
        var result = points
        result.insert(point, at: best.segment + 1)
        return result
    }

    /// The same curve with an extra point where `point` is, on the nearest piece.
    public func adding(_ point: CGPoint) -> CurvedLineShape { CurvedLineShape(points: Self.insert(point, into: points)) }

    /// Without point `index`. Nil when only two would be left (the caller makes it a straight line again).
    public func removing(_ index: Int) -> CurvedLineShape? {
        guard points.count > 2, points.indices.contains(index) else { return nil }
        var rest = points
        rest.remove(at: index)
        return CurvedLineShape(points: rest)
    }

    /// What is left after taking point `index` away: a curve, or a plain straight line once only the two ends remain.
    public func afterRemoving(_ index: Int) -> any AnnotationShape {
        guard let smaller = removing(index) else { return straightened }
        return smaller.points.count > 2 ? smaller : smaller.straightened
    }

    /// The straight line between the two ends.
    public var straightened: LineShape { LineShape(start: points[0], end: points[points.count - 1]) }

    /// A gently bent line from `start` to `end`: three points, the middle one pushed to the side by `bulge` times the length.
    /// What the Curved Arrow tool draws; the middle point is then dragged to shape it.
    public static func bent(from start: CGPoint, to end: CGPoint, bulge: CGFloat = 0.2) -> CurvedLineShape {
        let dx = end.x - start.x, dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 0 else { return CurvedLineShape(points: [start, start, end]) }
        let middle = CGPoint(x: (start.x + end.x) / 2 - dy / length * length * bulge, y: (start.y + end.y) / 2 + dx / length * length * bulge)
        return CurvedLineShape(points: [start, CGPoint(x: middle.x.rounded(), y: middle.y.rounded()), end])
    }

    /// Start and end swapped, so the heads trade places.
    public var reversed: CurvedLineShape { CurvedLineShape(points: points.reversed()) }
}
