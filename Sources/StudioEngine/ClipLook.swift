import CoreGraphics
import Foundation

/// How a picture that is not the canvas's shape is put on it.
public enum FitMode: String, Codable, CaseIterable, Sendable {
    case fit, fill, stretch
    public var title: String { self == .fit ? "Fit" : (self == .fill ? "Fill" : "Stretch") }
}

/// What shows around a picture that does not cover the canvas.
public struct CanvasBackdrop: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case black, color, blur
        public var title: String { self == .black ? "Black" : (self == .color ? "Colour" : "Blurred") }
    }
    public var kind: Kind
    /// Red, green, blue, 0...1, for `.color`.
    public var red: Double, green: Double, blue: Double
    public init(kind: Kind = .black, red: Double = 1, green: Double = 1, blue: Double = 1) {
        self.kind = kind; self.red = red; self.green = green; self.blue = blue
    }
}

/// How one clip's picture is shown: turned, mirrored, cropped, straightened and placed on the canvas. The file is never changed.
public struct ClipLook: Codable, Equatable, Sendable {
    public static let maximumStraighten = 45.0
    public static let maximumZoom = 4.0
    /// The smallest crop, as a fraction of the picture, in each direction.
    public static let smallestCrop = 0.05

    /// Quarter turns clockwise, 0...3.
    public var turns = 0
    public var flipHorizontal = false
    public var flipVertical = false
    /// What is kept, as fractions of the turned and mirrored picture, from its top left.
    public var crop = CGRect(x: 0, y: 0, width: 1, height: 1)
    /// Degrees clockwise. The picture is enlarged enough that no empty corners show.
    public var straighten = 0.0
    public var fit = FitMode.fit
    /// Enlargement on top of the fit, and where the middle of the picture sits, -1...1 of the room there is to move.
    public var zoom = 1.0
    public var panX = 0.0, panY = 0.0
    public var backdrop = CanvasBackdrop()
    public var colors = ClipColors()
    /// Set when the background is removed.
    public var cutout: Cutout?

    public init() {}

    private enum CodingKeys: String, CodingKey { case turns, flipHorizontal, flipVertical, crop, straighten, fit, zoom, panX, panY, backdrop, colors, cutout }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        turns = try c.decodeIfPresent(Int.self, forKey: .turns) ?? 0
        flipHorizontal = try c.decodeIfPresent(Bool.self, forKey: .flipHorizontal) ?? false
        flipVertical = try c.decodeIfPresent(Bool.self, forKey: .flipVertical) ?? false
        crop = try c.decodeIfPresent(CGRect.self, forKey: .crop) ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        straighten = try c.decodeIfPresent(Double.self, forKey: .straighten) ?? 0
        fit = try c.decodeIfPresent(FitMode.self, forKey: .fit) ?? .fit
        zoom = try c.decodeIfPresent(Double.self, forKey: .zoom) ?? 1
        panX = try c.decodeIfPresent(Double.self, forKey: .panX) ?? 0
        panY = try c.decodeIfPresent(Double.self, forKey: .panY) ?? 0
        backdrop = try c.decodeIfPresent(CanvasBackdrop.self, forKey: .backdrop) ?? CanvasBackdrop()
        colors = try c.decodeIfPresent(ClipColors.self, forKey: .colors) ?? ClipColors()
        cutout = try c.decodeIfPresent(Cutout.self, forKey: .cutout)
    }

    public var isPlain: Bool { self == ClipLook() }

    /// Values kept within what can be drawn.
    public var tidied: ClipLook {
        var copy = self
        copy.colors = colors.tidied
        copy.turns = ((turns % 4) + 4) % 4
        copy.straighten = min(max(straighten, -Self.maximumStraighten), Self.maximumStraighten)
        copy.zoom = min(max(zoom, 1), Self.maximumZoom)
        copy.panX = min(max(panX, -1), 1); copy.panY = min(max(panY, -1), 1)
        let w = min(max(crop.width, Self.smallestCrop), 1), h = min(max(crop.height, Self.smallestCrop), 1)
        copy.crop = CGRect(x: min(max(crop.minX, 0), 1 - w), y: min(max(crop.minY, 0), 1 - h), width: w, height: h)
        return copy
    }
}

/// A look over a stretch of the source clock, like a speed change.
public struct LookSegment: Codable, Equatable, Sendable {
    public var span: TimeSpan
    public var look: ClipLook
    public init(span: TimeSpan, look: ClipLook) { self.span = span; self.look = look }
}

extension Array where Element == LookSegment {
    public func look(at time: Double) -> ClipLook { last { $0.span.start <= time && time < $0.span.end }?.look ?? ClipLook() }

    /// Sets the look of one stretch, replacing what was there. A plain look removes it.
    public mutating func set(_ look: ClipLook, over span: TimeSpan) {
        guard !span.isEmpty else { return }
        var next: [LookSegment] = []
        for segment in self {
            guard segment.span.overlap(span) != nil else { next.append(segment); continue }
            if span.start - segment.span.start > 0.0005 { next.append(LookSegment(span: TimeSpan(segment.span.start, span.start), look: segment.look)) }
            if segment.span.end - span.end > 0.0005 { next.append(LookSegment(span: TimeSpan(span.end, segment.span.end), look: segment.look)) }
        }
        let look = look.tidied
        if !look.isPlain { next.append(LookSegment(span: span, look: look)) }
        next.sort { $0.span.start < $1.span.start }
        self = next.reduce(into: []) { joined, segment in
            if let last = joined.last, last.look == segment.look, abs(last.span.end - segment.span.start) < 0.0005 { joined[joined.count - 1].span.end = segment.span.end }
            else { joined.append(segment) }
        }
    }
}

/// The shape and size of the finished picture, when it is not simply the video's own.
public struct CanvasSpec: Codable, Equatable, Hashable, Sendable {
    public var name: String
    public var width: Int, height: Int

    public static let smallest = 64, largest = 4096

    public init(name: String, width: Int, height: Int) {
        self.name = name
        self.width = min(max(width, Self.smallest), Self.largest) & ~1
        self.height = min(max(height, Self.smallest), Self.largest) & ~1
    }

    public var size: CGSize { CGSize(width: width, height: height) }

    /// Plain shapes: as sharp as the video itself, whose shorter side they keep.
    public static let shapes: [(name: String, ratio: Double)] = [
        ("16:9", 16.0 / 9), ("9:16", 9.0 / 16), ("1:1", 1), ("4:5", 4.0 / 5), ("4:3", 4.0 / 3), ("3:4", 3.0 / 4), ("2:3", 2.0 / 3), ("21:9", 21.0 / 9),
    ]

    public static func shape(_ name: String, ratio: Double, video: CGSize) -> CanvasSpec {
        let short = min(max(Double(min(video.width, video.height)), 240), 2160)
        var width = ratio >= 1 ? short * ratio : short
        var height = ratio >= 1 ? short : short / ratio
        let over = max(width, height) / Double(largest)
        if over > 1 { width /= over; height /= over }
        return CanvasSpec(name: name, width: Int(width.rounded()), height: Int(height.rounded()))
    }

    /// The sizes each service asks for.
    public static let social: [CanvasSpec] = [
        CanvasSpec(name: "YouTube", width: 1920, height: 1080),
        CanvasSpec(name: "YouTube Shorts", width: 1080, height: 1920),
        CanvasSpec(name: "TikTok", width: 1080, height: 1920),
        CanvasSpec(name: "Instagram Reel", width: 1080, height: 1920),
        CanvasSpec(name: "Instagram Story", width: 1080, height: 1920),
        CanvasSpec(name: "Instagram Post", width: 1080, height: 1080),
        CanvasSpec(name: "Instagram Portrait", width: 1080, height: 1350),
        CanvasSpec(name: "Facebook Feed", width: 1080, height: 1350),
        CanvasSpec(name: "Facebook Story", width: 1080, height: 1920),
        CanvasSpec(name: "Snapchat", width: 1080, height: 1920),
        CanvasSpec(name: "LinkedIn Landscape", width: 1920, height: 1080),
        CanvasSpec(name: "LinkedIn Square", width: 1080, height: 1080),
        CanvasSpec(name: "LinkedIn Vertical", width: 1080, height: 1920),
        CanvasSpec(name: "X", width: 1280, height: 720),
        CanvasSpec(name: "Pinterest", width: 1000, height: 1500),
    ]
}

/// Where a clip's pixels go. All sizes are in pixels; all rectangles here have y pointing up, as Core Image does.
public struct LookGeometry: Equatable, Sendable {
    /// Turns the upright picture (origin bottom left) by the look's quarter turns and mirrors it.
    public let orient: CGAffineTransform
    /// What is kept, after `orient`.
    public let cropRect: CGRect
    /// Takes the cropped part to its place on the canvas, straightening it on the way.
    public let place: CGAffineTransform
    /// Where the clip shows on the canvas: the cropped part fitted, before anything outside the canvas is cut away.
    public let window: CGRect
    public let canvas: CGSize

    /// The picture's size after the quarter turns.
    public static func turned(_ display: CGSize, _ look: ClipLook) -> CGSize {
        look.turns % 2 == 0 ? display : CGSize(width: display.height, height: display.width)
    }

    public init(display: CGSize, canvas: CGSize, look: ClipLook) {
        let look = look.tidied
        self.canvas = canvas
        let w = max(display.width, 1), h = max(display.height, 1)

        var orient = CGAffineTransform(translationX: -w / 2, y: -h / 2)
        if look.turns != 0 { orient = orient.concatenating(CGAffineTransform(rotationAngle: -CGFloat(look.turns) * .pi / 2)) }        // clockwise
        if look.flipHorizontal || look.flipVertical { orient = orient.concatenating(CGAffineTransform(scaleX: look.flipHorizontal ? -1 : 1, y: look.flipVertical ? -1 : 1)) }
        let turned = Self.turned(CGSize(width: w, height: h), look)
        self.orient = orient.concatenating(CGAffineTransform(translationX: turned.width / 2, y: turned.height / 2))

        let crop = CGRect(x: look.crop.minX * turned.width, y: (1 - look.crop.maxY) * turned.height,
                          width: look.crop.width * turned.width, height: look.crop.height * turned.height)
        cropRect = crop

        var sx = canvas.width / crop.width, sy = canvas.height / crop.height
        switch look.fit {
        case .fit: sx = min(sx, sy); sy = sx
        case .fill: sx = max(sx, sy); sy = sx
        case .stretch: break
        }
        sx *= look.zoom; sy *= look.zoom
        let width = crop.width * sx, height = crop.height * sy
        // Panning moves within the part that hangs over the edge, or, when the picture is smaller, within the empty room.
        let x = (canvas.width - width) / 2 + CGFloat(look.panX) * abs(canvas.width - width) / 2
        let y = (canvas.height - height) / 2 - CGFloat(look.panY) * abs(canvas.height - height) / 2
        window = CGRect(x: x, y: y, width: width, height: height)

        var place = CGAffineTransform(translationX: -crop.midX, y: -crop.midY)
        if look.straighten != 0 {
            let angle = CGFloat(abs(look.straighten)) * .pi / 180
            let grow = cos(angle) + sin(angle) * max(crop.width / crop.height, crop.height / crop.width)
            place = place.concatenating(CGAffineTransform(rotationAngle: -CGFloat(look.straighten) * .pi / 180)).concatenating(CGAffineTransform(scaleX: grow, y: grow))
        }
        self.place = place.concatenating(CGAffineTransform(scaleX: sx, y: sy)).concatenating(CGAffineTransform(translationX: window.midX, y: window.midY))
    }

    /// Where a point of the upright picture (fractions from its top left) lands, as fractions of the canvas from its top left; nil when
    /// it was cropped away.
    public func canvasPoint(x: Double, y: Double, display: CGSize) -> CGPoint? {
        let turned = CGPoint(x: x * display.width, y: (1 - y) * display.height).applying(orient)
        guard cropRect.insetBy(dx: -0.5, dy: -0.5).contains(turned) else { return nil }
        let placed = turned.applying(place)
        return CGPoint(x: placed.x / canvas.width, y: 1 - placed.y / canvas.height)
    }
}

/// Dragging the crop box. Rectangles are fractions of the picture from its top left; `aspect` is the wanted width over height of the box
/// in those same fractions (already allowing for the picture's own shape), nil for free.
public enum CropDrag {
    public enum Handle: CaseIterable, Sendable {
        case move, topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left
        var edges: (left: Bool, right: Bool, top: Bool, bottom: Bool) {
            (self == .topLeft || self == .left || self == .bottomLeft, self == .topRight || self == .right || self == .bottomRight,
             self == .topLeft || self == .top || self == .topRight, self == .bottomLeft || self == .bottom || self == .bottomRight)
        }
    }

    public static func apply(_ start: CGRect, handle: Handle, dx: Double, dy: Double, aspect: Double? = nil, fromCenter: Bool = false) -> CGRect {
        let least = ClipLook.smallestCrop
        if handle == .move {
            return CGRect(x: min(max(start.minX + dx, 0), 1 - start.width), y: min(max(start.minY + dy, 0), 1 - start.height), width: start.width, height: start.height)
        }
        let e = handle.edges
        var left = start.minX, right = start.maxX, top = start.minY, bottom = start.maxY
        if e.left { left = min(max(0, left + dx), right - least); if fromCenter { right = min(1, start.maxX - (left - start.minX)) } }
        if e.right { right = max(min(1, right + dx), left + least); if fromCenter { left = max(0, start.minX - (right - start.maxX)) } }
        if e.top { top = min(max(0, top + dy), bottom - least); if fromCenter { bottom = min(1, start.maxY - (top - start.minY)) } }
        if e.bottom { bottom = max(min(1, bottom + dy), top + least); if fromCenter { top = max(0, start.minY - (bottom - start.maxY)) } }
        var rect = CGRect(x: left, y: top, width: right - left, height: bottom - top)
        if let aspect, aspect > 0 {
            var width = rect.width, height = rect.height
            if e.left || e.right { height = width / aspect } else { width = height * aspect }
            // Shrink, keeping the shape, until it fits from the edges that stay put.
            let anchorX = fromCenter ? start.midX : (e.left ? start.maxX : (e.right ? start.minX : start.midX))
            let anchorY = fromCenter ? start.midY : (e.top ? start.maxY : (e.bottom ? start.minY : start.midY))
            let roomX = fromCenter || !(e.left || e.right) ? 2 * min(anchorX, 1 - anchorX) : (e.left ? anchorX : 1 - anchorX)
            let roomY = fromCenter || !(e.top || e.bottom) ? 2 * min(anchorY, 1 - anchorY) : (e.top ? anchorY : 1 - anchorY)
            let shrink = min(1, roomX / width, roomY / height)
            width *= shrink; height *= shrink
            let x = fromCenter || !(e.left || e.right) ? anchorX - width / 2 : (e.left ? anchorX - width : anchorX)
            let y = fromCenter || !(e.top || e.bottom) ? anchorY - height / 2 : (e.top ? anchorY - height : anchorY)
            rect = CGRect(x: x, y: y, width: width, height: height)
        }
        return rect
    }

    /// The largest box of `aspect` in the middle of the picture.
    public static func centered(aspect: Double) -> CGRect {
        let width = min(1, aspect), height = min(1, 1 / aspect)
        return CGRect(x: (1 - width) / 2, y: (1 - height) / 2, width: width, height: height)
    }
}
