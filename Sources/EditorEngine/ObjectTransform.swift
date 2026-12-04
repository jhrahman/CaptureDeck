import CoreGraphics
import Foundation

/// Geometry for turning and resizing one object that may already be turned. Pure, so it is unit-tested.
public enum ObjectTransform {
    private static let huge = CGRect(x: -1_000_000, y: -1_000_000, width: 2_000_000, height: 2_000_000)

    /// Where a handle of the object's box shows on the picture (the box's point, turned with the object).
    public static func handlePoint(_ handle: SelectionHandle, of annotation: Annotation) -> CGPoint {
        handle.anchor(in: annotation.bounds).applying(annotation.rotationTransform)
    }

    /// Where the turn handle shows: above the middle of the top edge, `distance` away, on the object's own "up".
    public static func rotationHandle(of annotation: Annotation, distance: CGFloat) -> CGPoint {
        let box = annotation.bounds
        return CGPoint(x: box.midX, y: box.minY - distance).applying(annotation.rotationTransform)
    }

    /// The angle that points the object's "up" at `pointer`. `snap` rounds to 15° steps, and always lands on 0°, 90°, 180°, 270°.
    public static func angle(of annotation: Annotation, towards pointer: CGPoint, snap: Bool) -> Double {
        let center = annotation.center
        guard hypot(pointer.x - center.x, pointer.y - center.y) > 0.5 else { return annotation.rotation }
        var angle = Double(atan2(pointer.y - center.y, pointer.x - center.x)) + .pi / 2
        if snap {
            let step = Double.pi / 12
            angle = (angle / step).rounded() * step
        }
        return Annotation.normalized(angle)
    }

    /// Which handle of the (turned) box is at `point`, within `tolerance`.
    public static func handle(at point: CGPoint, of annotation: Annotation, tolerance: CGFloat) -> SelectionHandle? {
        RectSelectionEditing.handleHit(rect: annotation.bounds, point: annotation.unrotated(point), tolerance: tolerance)
    }

    /// The object after dragging `handle` to `pointer`. Works in the object's own frame, so a turned object resizes along its own
    /// edges, and the opposite corner stays exactly where it was on the picture.
    public static func resized(_ annotation: Annotation, handle: SelectionHandle, pointer: CGPoint, keepProportions: Bool = false) -> Annotation {
        let start = annotation.bounds
        let local = annotation.unrotated(pointer)
        let anchor = handle.anchor(in: start)
        var target = RectSelectionEditing.dragged(start, handle: handle, by: CGSize(width: local.x - anchor.x, height: local.y - anchor.y), within: huge)
        if keepProportions, handle.isCorner, start.width > 0, start.height > 0 {
            let ratio = start.width / start.height
            if target.width / max(target.height, 0.0001) > ratio { target.size.width = target.height * ratio } else { target.size.height = target.width / ratio }
            // Keep the corner opposite the handle where it was.
            let opposite = handle.opposite.anchor(in: start)
            target.origin = CGPoint(x: opposite.x == start.minX ? opposite.x : opposite.x - target.width,
                                    y: opposite.y == start.minY ? opposite.y : opposite.y - target.height)
        }
        let scaled = annotation.shape.applying(RectSelectionEditing.transform(from: start, to: target))
        var result = Annotation(id: annotation.id, shape: scaled, style: annotation.style, rotation: annotation.rotation)
        guard annotation.isRotated else { return result }

        // The box grew around its own centre; slide the object so the opposite corner is back where it was on the picture.
        let fixed = handle.opposite
        let before = fixed.anchor(in: start).applying(annotation.rotationTransform)
        let after = fixed.anchor(in: result.bounds).applying(result.rotationTransform)
        let shift = CGAffineTransform(translationX: before.x - after.x, y: before.y - after.y)
        result = Annotation(id: annotation.id, shape: result.shape.applying(shift), style: annotation.style, rotation: annotation.rotation)
        return result
    }
}

extension SelectionHandle {
    var isCorner: Bool { self == .topLeft || self == .topRight || self == .bottomLeft || self == .bottomRight }

    /// The handle across the box from this one.
    var opposite: SelectionHandle {
        switch self {
        case .topLeft: .bottomRight
        case .top: .bottom
        case .topRight: .bottomLeft
        case .right: .left
        case .bottomRight: .topLeft
        case .bottom: .top
        case .bottomLeft: .topRight
        case .left: .right
        case .move: .move
        }
    }

    /// The point of `rect` this handle grabs.
    public func anchor(in rect: CGRect) -> CGPoint {
        switch self {
        case .topLeft: CGPoint(x: rect.minX, y: rect.minY)
        case .top: CGPoint(x: rect.midX, y: rect.minY)
        case .topRight: CGPoint(x: rect.maxX, y: rect.minY)
        case .right: CGPoint(x: rect.maxX, y: rect.midY)
        case .bottomRight: CGPoint(x: rect.maxX, y: rect.maxY)
        case .bottom: CGPoint(x: rect.midX, y: rect.maxY)
        case .bottomLeft: CGPoint(x: rect.minX, y: rect.maxY)
        case .left: CGPoint(x: rect.minX, y: rect.midY)
        case .move: CGPoint(x: rect.midX, y: rect.midY)
        }
    }
}
