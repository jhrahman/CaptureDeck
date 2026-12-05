import CoreGraphics
import Foundation

/// The geometry and drawing of one kind of annotation (rectangle, arrow, text, ...).
///
/// To add a new kind: write a type that conforms to this protocol and add it to
/// `AnnotationRegistry.decoders`. Nothing else in the engine needs to change: drawing, hit-testing,
/// moving, resizing, undo and saving all work through this protocol.
///
/// Coordinates are image pixels with the origin at the top-left (y grows downward).
public protocol AnnotationShape: Sendable {
    /// Stable name stored in saved files. Never change one.
    static var typeID: String { get }
    var shapeType: String { get }

    /// Tight bounds of the geometry (without the stroke width). Used for selection handles.
    var geometryBounds: CGRect { get }

    /// Draws with `style`. The renderer has already set up the coordinate system and whole-object opacity.
    func draw(in context: CGContext, style: AnnotationStyle)

    /// `tolerance` is extra reach in image pixels (so thin lines are easy to click).
    func hitTest(_ point: CGPoint, style: AnnotationStyle, tolerance: CGFloat) -> Bool

    /// The shape after a move / scale / rotate of the picture or of the object itself.
    func applying(_ transform: CGAffineTransform) -> any AnnotationShape

    /// JSON for saving.
    func payload() throws -> Data

    /// Extra drag handles beyond the eight around the bounds (a speech bubble's tail tip). Image pixels.
    var extraHandles: [CGPoint] { get }
    /// The shape after dragging extra handle `index` to `point`.
    func movingHandle(_ index: Int, to point: CGPoint) -> any AnnotationShape
    /// True when the extra handles replace the eight box handles (a line is aimed by its two ends, not resized as a box).
    var handlesReplaceBounds: Bool { get }
    /// Whether the user can turn this kind of object (a line is aimed instead, and effects work on the picture under them).
    var supportsRotation: Bool { get }
}

public extension AnnotationShape {
    var shapeType: String { Self.typeID }
    var extraHandles: [CGPoint] { [] }
    func movingHandle(_ index: Int, to point: CGPoint) -> any AnnotationShape { self }
    var handlesReplaceBounds: Bool { false }
    var supportsRotation: Bool { !handlesReplaceBounds }
}

/// A shape that works on the picture underneath it (blur, pixelate, spotlight, magnifier), so it needs to see it.
/// `backdrop` is the original picture, in the same pixel coordinates as the shape.
public protocol BackdropAnnotationShape: AnnotationShape {
    func draw(in context: CGContext, style: AnnotationStyle, backdrop: CGImage)
}

public extension BackdropAnnotationShape {
    /// Without a backdrop there is nothing to work on.
    func draw(in context: CGContext, style: AnnotationStyle) {}
    /// An effect looks at the picture under it, so turning it would not mean anything.
    var supportsRotation: Bool { false }
}

/// An annotation on the picture: a shape plus how it looks, and how far it is turned.
public struct Annotation: Identifiable, Sendable {
    public let id: UUID
    public var shape: any AnnotationShape
    public var style: AnnotationStyle
    /// Clockwise turn in radians around the centre of the shape's bounds. 0 for an upright object.
    public var rotation: Double

    public init(id: UUID = UUID(), shape: any AnnotationShape, style: AnnotationStyle, rotation: Double = 0) {
        self.id = id
        self.shape = shape
        self.style = style
        self.rotation = shape.supportsRotation ? Annotation.normalized(rotation) : 0
    }

    /// An angle in (-π, π], with float noise near 0 removed.
    static func normalized(_ angle: Double) -> Double {
        guard angle.isFinite else { return 0 }
        var a = angle.truncatingRemainder(dividingBy: 2 * .pi)
        if a > .pi { a -= 2 * .pi } else if a <= -.pi { a += 2 * .pi }
        return abs(a) < 1e-9 ? 0 : a
    }

    /// The geometry's box, before any turn.
    public var bounds: CGRect { shape.geometryBounds }
    public var center: CGPoint { CGPoint(x: bounds.midX, y: bounds.midY) }
    public var isRotated: Bool { rotation != 0 }

    /// The transform that turns the shape from its upright pose into where it shows.
    public var rotationTransform: CGAffineTransform {
        guard isRotated else { return .identity }
        let c = center
        return CGAffineTransform(translationX: c.x, y: c.y).rotated(by: CGFloat(rotation)).translatedBy(x: -c.x, y: -c.y)
    }

    /// The box around the object as it shows (the turned corners).
    public var visualBounds: CGRect {
        guard isRotated else { return bounds }
        return bounds.applying(rotationTransform)
    }

    /// Where `point` (as shown) lies in the object's own upright frame.
    public func unrotated(_ point: CGPoint) -> CGPoint { isRotated ? point.applying(rotationTransform.inverted()) : point }

    public func hitTest(_ point: CGPoint, tolerance: CGFloat) -> Bool {
        shape.hitTest(unrotated(point), style: style, tolerance: tolerance)
    }

    /// Moves, scales or turns the picture or the object as a whole (a crop, a flip, a drag).
    public func applying(_ transform: CGAffineTransform) -> Annotation {
        let determinant = transform.a * transform.d - transform.b * transform.c
        let turnsOrFlips = abs(transform.b) > 1e-9 || abs(transform.c) > 1e-9 || determinant < 0
        guard turnsOrFlips, shape.supportsRotation else {
            return Annotation(id: id, shape: shape.applying(transform), style: style, rotation: rotation)
        }
        let angle = Double(atan2(transform.b, transform.a))
        let isQuarterTurn = abs(abs(sin(angle * 2))) < 1e-6          // a multiple of 90°
        if determinant < 0 {
            // A flip of the whole picture: the box mirrors, and so does the object's turn.
            let mirrored = Double(atan2(-transform.b, -transform.a)) - rotation
            return Annotation(id: id, shape: shape.applying(transform), style: style, rotation: mirrored)
        }
        if isQuarterTurn {
            return Annotation(id: id, shape: shape.applying(transform), style: style, rotation: rotation + angle)
        }
        // Any other turn of the picture: the object keeps its size, moves with its centre and turns by the same angle.
        let moved = center.applying(transform)
        let shift = CGAffineTransform(translationX: moved.x - center.x, y: moved.y - center.y)
        return Annotation(id: id, shape: shape.applying(shift), style: style, rotation: rotation + angle)
    }

    /// The same object turned to `angle`.
    public func rotated(to angle: Double) -> Annotation { Annotation(id: id, shape: shape, style: style, rotation: angle) }

    /// True if both look exactly the same (same kind of shape, same geometry, same style, same turn).
    func looksSame(as other: Annotation) -> Bool {
        style == other.style && rotation == other.rotation && shape.shapeType == other.shape.shapeType
            && (try? shape.payload()) == (try? other.shape.payload())
    }

    /// Same object, new copy (a fresh id), moved by `offset`.
    public func duplicated(offset: CGSize) -> Annotation {
        Annotation(shape: shape.applying(CGAffineTransform(translationX: offset.width, y: offset.height)), style: style, rotation: rotation)
    }
}

/// How an annotation is stored in a saved file.
public struct AnnotationRecord: Codable, Sendable {
    public let id: UUID
    public let type: String
    public let style: AnnotationStyle
    public let payload: Data
    /// Missing in files saved before objects could be turned.
    public let rotation: Double?

    public init(id: UUID, type: String, style: AnnotationStyle, payload: Data, rotation: Double? = nil) {
        (self.id, self.type, self.style, self.payload, self.rotation) = (id, type, style, payload, rotation)
    }
}

public extension Annotation {
    func record() throws -> AnnotationRecord {
        AnnotationRecord(id: id, type: shape.shapeType, style: style, payload: try shape.payload(), rotation: isRotated ? rotation : nil)
    }

    init(record: AnnotationRecord) {
        self.init(id: record.id, shape: AnnotationRegistry.shape(typeID: record.type, payload: record.payload), style: record.style, rotation: record.rotation ?? 0)
    }
}

/// Maps saved type names back to shapes.
public enum AnnotationRegistry {
    typealias Decoder = @Sendable (Data) throws -> any AnnotationShape

    /// Every known shape type. Add new shapes here.
    static let decoders: [String: Decoder] = [
        RectangleShape.typeID: { try JSONDecoder().decode(RectangleShape.self, from: $0) },
        EllipseShape.typeID: { try JSONDecoder().decode(EllipseShape.self, from: $0) },
        LineShape.typeID: { try JSONDecoder().decode(LineShape.self, from: $0) },
        CurvedLineShape.typeID: { try JSONDecoder().decode(CurvedLineShape.self, from: $0) },
        PencilShape.typeID: { try JSONDecoder().decode(PencilShape.self, from: $0) },
        HighlighterShape.typeID: { try JSONDecoder().decode(HighlighterShape.self, from: $0) },
        BlurShape.typeID: { try JSONDecoder().decode(BlurShape.self, from: $0) },
        SmartEraseShape.typeID: { try JSONDecoder().decode(SmartEraseShape.self, from: $0) },
        PixelateShape.typeID: { try JSONDecoder().decode(PixelateShape.self, from: $0) },
        RedactBrushShape.typeID: { try JSONDecoder().decode(RedactBrushShape.self, from: $0) },
        FillShape.typeID: { try JSONDecoder().decode(FillShape.self, from: $0) },
        SpotlightShape.typeID: { try JSONDecoder().decode(SpotlightShape.self, from: $0) },
        MagnifierShape.typeID: { try JSONDecoder().decode(MagnifierShape.self, from: $0) },
        TextShape.typeID: { try JSONDecoder().decode(TextShape.self, from: $0) },
        CalloutShape.typeID: { try JSONDecoder().decode(CalloutShape.self, from: $0) },
        StepShape.typeID: { try JSONDecoder().decode(StepShape.self, from: $0) },
        StampShape.typeID: { try JSONDecoder().decode(StampShape.self, from: $0) },
        MeasureShape.typeID: { try JSONDecoder().decode(MeasureShape.self, from: $0) },
    ]

    /// Unknown or damaged types are kept untouched (as `UnknownShape`), so a file saved by a newer
    /// version is never destroyed by an older one.
    public static func shape(typeID: String, payload: Data) -> any AnnotationShape {
        if let decode = decoders[typeID], let shape = try? decode(payload) { return shape }
        return UnknownShape(storedType: typeID, storedPayload: payload)
    }
}

/// Placeholder for a shape type this version does not know. It is not drawn, but it is saved back unchanged.
public struct UnknownShape: AnnotationShape {
    public static let typeID = "unknown"
    public let storedType: String
    public let storedPayload: Data

    public var shapeType: String { storedType }
    public var geometryBounds: CGRect { .zero }
    public func draw(in context: CGContext, style: AnnotationStyle) {}
    public func hitTest(_ point: CGPoint, style: AnnotationStyle, tolerance: CGFloat) -> Bool { false }
    public func applying(_ transform: CGAffineTransform) -> any AnnotationShape { self }
    public func payload() throws -> Data { storedPayload }
}
