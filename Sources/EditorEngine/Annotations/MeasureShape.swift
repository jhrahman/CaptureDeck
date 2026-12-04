import CoreGraphics
import Foundation

/// A unit the Measure tool can read distances in.
public enum MeasureUnit: String, Codable, Sendable, CaseIterable {
    case px, pt, mm, cm, `in`, ft, m

    public var title: String { rawValue }
    /// How the unit is called in a menu or tooltip.
    public var longName: String {
        switch self {
        case .px: "Pixels"
        case .pt: "Points"
        case .mm: "Millimeters"
        case .cm: "Centimeters"
        case .in: "Inches"
        case .ft: "Feet"
        case .m: "Meters"
        }
    }
    /// How many of this unit make an inch.
    var perInch: Double { 25.4 * perMillimetre }
    /// How many of this unit are in one millimetre (so units convert into each other).
    var perMillimetre: Double {
        switch self {
        case .px: 1
        case .pt: 72 / 25.4
        case .m: 0.001
        case .mm: 1
        case .cm: 0.1
        case .in: 1 / 25.4
        case .ft: 1 / 304.8
        }
    }
}

/// How many real-world units one picture pixel stands for. Pixels are the default; "Set scale" calibrates it against
/// something of known size.
public struct MeasurementScale: Codable, Equatable, Sendable {
    public var unit: MeasureUnit
    /// Units per pixel (1 for pixels).
    public var unitsPerPixel: Double
    /// True when the scale is a guess from the screen's resolution, not measured against something real. The label then says "≈".
    public var isEstimate: Bool

    public static let pixels = MeasurementScale(unit: .px, unitsPerPixel: 1)

    public init(unit: MeasureUnit, unitsPerPixel: Double, isEstimate: Bool = false) {
        self.unit = unit
        self.unitsPerPixel = unitsPerPixel.isFinite && unitsPerPixel > 0 ? unitsPerPixel : 1
        self.isEstimate = isEstimate && unit != .px
    }

    private enum CodingKeys: String, CodingKey { case unit, unitsPerPixel, isEstimate }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(unit: try c.decode(MeasureUnit.self, forKey: .unit), unitsPerPixel: try c.decode(Double.self, forKey: .unitsPerPixel),
                  isEstimate: try c.decodeIfPresent(Bool.self, forKey: .isEstimate) ?? false)
    }

    /// A first guess for any real unit with no calibration: a point is 1/72 inch on the screen the picture came from, so a picture
    /// captured at `pixelsPerPoint` (2 on Retina) has `72 × pixelsPerPoint` pixels to the inch. It reads as an estimate until the
    /// user presses Set scale and measures something real.
    public static func estimated(unit: MeasureUnit, pixelsPerPoint: Double) -> MeasurementScale {
        guard unit != .px else { return .pixels }
        let pixelsPerInch = 72 * max(pixelsPerPoint, 0.1)
        return MeasurementScale(unit: unit, unitsPerPixel: unit.perInch / pixelsPerInch, isEstimate: true)
    }

    /// The scale where `pixels` of the picture are `length` of `unit`.
    public static func calibrated(pixels: Double, length: Double, unit: MeasureUnit) -> MeasurementScale? {
        guard pixels > 0, length > 0, pixels.isFinite, length.isFinite else { return nil }
        return MeasurementScale(unit: unit, unitsPerPixel: length / pixels, isEstimate: false)
    }

    /// The same real distances, shown in another unit.
    public func converted(to newUnit: MeasureUnit) -> MeasurementScale {
        guard unit != .px, newUnit != .px else { return newUnit == .px ? .pixels : self }
        return MeasurementScale(unit: newUnit, unitsPerPixel: unitsPerPixel / unit.perMillimetre * newUnit.perMillimetre, isEstimate: isEstimate)
    }

    /// "248 px", "12.4 mm".
    public func label(forPixels pixels: Double) -> String {
        let value = pixels * unitsPerPixel
        if unit == .px { return "\(Int(value.rounded())) px" }
        // Enough decimals to show about three digits, whatever the unit: 1,240 mm, 12.4 cm, 4.88 in, 0.063 m.
        let places = value >= 100 ? 0 : (value >= 10 ? 1 : (value >= 1 ? 2 : 3))
        return (isEstimate ? "≈ " : "") + String(format: "%.\(places)f %@", value, unit.title)
    }
}

/// A ruler on the picture: two end marks, a line and the distance in a label. The label sits beside the middle of the line, and can be
/// dragged anywhere (a thin leader line then joins it to the ruler).
public struct MeasureShape: AnnotationShape, Codable, Equatable {
    public static let typeID = "measure"
    public var start: CGPoint
    public var end: CGPoint
    public var scale: MeasurementScale
    /// How far the label has been dragged from its usual place (picture pixels).
    public var labelOffset: CGPoint

    public init(start: CGPoint, end: CGPoint, scale: MeasurementScale = .pixels, labelOffset: CGPoint = .zero) {
        self.start = start
        self.end = end
        self.scale = scale
        self.labelOffset = labelOffset
    }

    private enum CodingKeys: String, CodingKey { case start, end, scale, labelOffset }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(start: try c.decode(CGPoint.self, forKey: .start), end: try c.decode(CGPoint.self, forKey: .end),
                  scale: try c.decode(MeasurementScale.self, forKey: .scale),
                  labelOffset: try c.decodeIfPresent(CGPoint.self, forKey: .labelOffset) ?? .zero)
    }

    /// The length in picture pixels.
    public var pixelLength: Double { Double(hypot(end.x - start.x, end.y - start.y)) }
    public var label: String { scale.label(forPixels: pixelLength) }

    public var geometryBounds: CGRect { boundingRect(of: [start, end]) }
    public var handlesReplaceBounds: Bool { true }
    public var extraHandles: [CGPoint] { [start, end] }

    public func movingHandle(_ index: Int, to point: CGPoint) -> any AnnotationShape {
        var copy = self
        if index == 0 { copy.start = point } else { copy.end = point }
        return copy
    }

    /// The same ruler with the label dragged by `delta` more.
    public func movingLabel(by delta: CGSize) -> MeasureShape {
        var copy = self
        copy.labelOffset = CGPoint(x: labelOffset.x + delta.width, y: labelOffset.y + delta.height)
        return copy
    }

    // MARK: Layout

    private func labelStyle(_ style: AnnotationStyle) -> AnnotationStyle {
        var text = style
        text.fontSize = max(Double(style.fontSize) * 0.55, 11)
        text.bold = true
        text.alignment = .center
        text.strokeColor = .white
        return text
    }

    private func tickLength(_ style: AnnotationStyle) -> CGFloat { max(CGFloat(max(style.lineWidth, 1)) * 2.5, 8) }

    /// Where the label is on the picture.
    public func labelRect(style: AnnotationStyle) -> CGRect {
        let textStyle = labelStyle(style)
        let textWidth = TextRenderer.suggestedSize(of: label, style: textStyle, width: 10_000).width
        let pill = CGSize(width: textWidth + 14, height: CGFloat(textStyle.fontSize) + 10)
        let angle = atan2(end.y - start.y, end.x - start.x)
        let middle = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
        let gap = tickLength(style) / 2 + pill.height / 2 + 4
        // Beside the line, on the side that faces up the screen.
        let side: CGFloat = (-cos(angle)) <= 0 ? 1 : -1
        let center = CGPoint(x: middle.x - sin(angle) * gap * side + labelOffset.x, y: middle.y + cos(angle) * gap * side + labelOffset.y)
        return CGRect(x: center.x - pill.width / 2, y: center.y - pill.height / 2, width: pill.width, height: pill.height)
    }

    public func draw(in context: CGContext, style: AnnotationStyle) {
        guard pixelLength > 0.5 else { return }
        let width = CGFloat(max(style.lineWidth, 1))
        context.saveGState()
        context.setStrokeColor(style.strokeColor.cgColor)
        context.setLineWidth(width)
        context.setLineCap(.round)
        context.move(to: start); context.addLine(to: end); context.strokePath()

        // A short bar across each end, like a ruler.
        let angle = atan2(end.y - start.y, end.x - start.x)
        let tick = tickLength(style)
        let normal = CGPoint(x: -sin(angle) * tick / 2, y: cos(angle) * tick / 2)
        for p in [start, end] {
            context.move(to: CGPoint(x: p.x - normal.x, y: p.y - normal.y))
            context.addLine(to: CGPoint(x: p.x + normal.x, y: p.y + normal.y))
        }
        context.strokePath()

        let box = labelRect(style: style)
        // A label dragged far from the line is joined to it by a thin leader.
        if hypot(labelOffset.x, labelOffset.y) > 14 {
            let middle = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
            context.setLineWidth(max(width / 2, 1))
            context.setLineDash(phase: 0, lengths: [4, 3])
            context.move(to: middle); context.addLine(to: CGPoint(x: box.midX, y: box.midY)); context.strokePath()
            context.setLineDash(phase: 0, lengths: [])
        }
        context.setFillColor(style.strokeColor.cgColor)
        context.addPath(CGPath(roundedRect: box, cornerWidth: box.height / 2, cornerHeight: box.height / 2, transform: nil))
        context.fillPath()
        TextRenderer.draw(label, in: box, style: labelStyle(style), verticallyCentered: true, in: context)
        context.restoreGState()
    }

    public func hitTest(_ point: CGPoint, style: AnnotationStyle, tolerance: CGFloat) -> Bool {
        labelRect(style: style).insetBy(dx: -tolerance, dy: -tolerance).contains(point)
            || distance(from: point, toSegment: start, end) <= tolerance + CGFloat(style.lineWidth) / 2 + 3
    }

    public func applying(_ transform: CGAffineTransform) -> any AnnotationShape {
        func tidy(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x * 1000).rounded() / 1000, y: (p.y * 1000).rounded() / 1000) }
        // Resizing the whole picture changes how many pixels a real distance takes, so the scale follows it.
        let factor = Double(hypot(transform.a, transform.b))
        var scale = scale
        if factor > 0, abs(factor - 1) > 1e-9 { scale = MeasurementScale(unit: scale.unit, unitsPerPixel: scale.unitsPerPixel / factor, isEstimate: scale.isEstimate) }
        // The label's offset is a direction, so it takes the turn and the scale of the transform but not its shift.
        let moved = CGPoint(x: transform.a * labelOffset.x + transform.c * labelOffset.y, y: transform.b * labelOffset.x + transform.d * labelOffset.y)
        return MeasureShape(start: tidy(start.applying(transform)), end: tidy(end.applying(transform)), scale: scale, labelOffset: tidy(moved))
    }

    public func payload() throws -> Data { try AnnotationJSON.encode(self) }
}
