import CoreGraphics
import CoreModels
import Foundation
import ImageIO

/// Where the existing picture sits when the canvas is resized.
public enum CanvasAnchor: String, Sendable, Codable, CaseIterable {
    case topLeft, top, topRight, left, center, right, bottomLeft, bottom, bottomRight

    /// Horizontal and vertical position as fractions (0 = left/top, 1 = right/bottom).
    public var fractions: (x: CGFloat, y: CGFloat) {
        switch self {
        case .topLeft: (0, 0)
        case .top: (0.5, 0)
        case .topRight: (1, 0)
        case .left: (0, 0.5)
        case .center: (0.5, 0.5)
        case .right: (1, 0.5)
        case .bottomLeft: (0, 1)
        case .bottom: (0.5, 1)
        case .bottomRight: (1, 1)
        }
    }
}

/// A change to the picture itself (as opposed to annotations drawn on top of it).
/// The document keeps the original image untouched and a list of these; the working image is derived.
public enum ImageOperation: Sendable, Equatable, Codable {
    /// Keep this rectangle (pixels, origin top-left).
    case crop(CGRect)
    case resize(width: Int, height: Int)
    /// Clockwise quarter turns (1 = 90°, 2 = 180°, 3 = 270°).
    case rotate(quarterTurns: Int)
    case flipHorizontal
    case flipVertical
    /// Makes the canvas a new size (pixels). The picture stays where `anchor` says; new area is `fill`.
    case canvasSize(width: Int, height: Int, anchor: CanvasAnchor, fill: RGBAColor)
    /// Rotates clockwise by any angle; the canvas grows to hold the result and the corners are `fill`.
    case rotateByAngle(degrees: Double, fill: RGBAColor)
    /// Erases the pixels inside a rectangle (they become transparent). Pixels, origin top-left.
    case clearArea(CGRect)
    /// Erases the pixels inside an outline.
    case clearPolygon([CGPoint])
    /// Paints a rectangle with a solid colour.
    case fillArea(CGRect, RGBAColor)
    /// Paints the inside of an outline with a solid colour.
    case fillPolygon([CGPoint], RGBAColor)
    /// Keeps only what a mask lets through (a cut-out of the main subject). `mask` is a grey PNG the size of the picture at this
    /// point: white keeps, black removes. What is removed becomes transparent, or `fill` when that has any opacity.
    case maskBackground(mask: Data, fill: RGBAColor)

    public var name: String {
        switch self {
        case .crop: "Crop"
        case .resize: "Resize"
        case .rotate(let q): q % 4 == 3 ? "Rotate Left" : (q % 4 == 1 ? "Rotate Right" : "Rotate 180°")
        case .flipHorizontal: "Flip Horizontal"
        case .flipVertical: "Flip Vertical"
        case .canvasSize: "Canvas Size"
        case .rotateByAngle(let degrees, _): "Rotate \(Self.format(degrees))°"
        case .clearArea, .clearPolygon: "Delete Area"
        case .fillArea, .fillPolygon: "Fill Area"
        case .maskBackground: "Remove Background"
        }
    }

    /// False for operations that only repaint pixels inside the picture (the picture keeps its size, so a selection still applies).
    public var changesShape: Bool {
        switch self {
        case .clearArea, .clearPolygon, .fillArea, .fillPolygon, .maskBackground: false
        default: true
        }
    }

    private static func format(_ degrees: Double) -> String {
        degrees == degrees.rounded() ? String(Int(degrees)) : String(format: "%.1f", degrees)
    }

    /// Returns the transformed image, or nil if the operation does not make sense for this image
    /// (empty crop, zero size, absurdly large result).
    public func apply(to image: CGImage) -> CGImage? {
        let w = image.width, h = image.height
        switch self {
        case .crop(let rect):
            let r = rect.integral.intersection(CGRect(x: 0, y: 0, width: w, height: h))
            guard !r.isNull, r.width >= 1, r.height >= 1 else { return nil }
            guard let ctx = Self.context(width: Int(r.width), height: Int(r.height), like: image) else { return nil }
            ctx.draw(image, in: CGRect(x: -r.minX, y: -(CGFloat(h) - r.maxY), width: CGFloat(w), height: CGFloat(h)))
            return ctx.makeImage()

        case .resize(let nw, let nh):
            guard nw >= 1, nh >= 1, nw <= 30_000, nh <= 30_000 else { return nil }
            guard let ctx = Self.context(width: nw, height: nh, like: image) else { return nil }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: nw, height: nh))
            return ctx.makeImage()

        case .rotate(let turns):
            let q = ((turns % 4) + 4) % 4
            if q == 0 { return image }
            let (nw, nh) = q % 2 == 1 ? (h, w) : (w, h)
            guard let ctx = Self.context(width: nw, height: nh, like: image) else { return nil }
            ctx.translateBy(x: CGFloat(nw) / 2, y: CGFloat(nh) / 2)
            ctx.rotate(by: -CGFloat(q) * .pi / 2)          // clockwise on screen = negative in CG's y-up space
            ctx.draw(image, in: CGRect(x: -CGFloat(w) / 2, y: -CGFloat(h) / 2, width: CGFloat(w), height: CGFloat(h)))
            return ctx.makeImage()

        case .flipHorizontal:
            guard let ctx = Self.context(width: w, height: h, like: image) else { return nil }
            ctx.translateBy(x: CGFloat(w), y: 0)
            ctx.scaleBy(x: -1, y: 1)
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return ctx.makeImage()

        case .canvasSize(let nw, let nh, let anchor, let fill):
            guard nw >= 1, nh >= 1, nw <= 30_000, nh <= 30_000 else { return nil }
            guard let ctx = Self.context(width: nw, height: nh, like: image) else { return nil }
            ctx.setFillColor(fill.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: nw, height: nh))
            let f = anchor.fractions
            let left = (CGFloat(nw - w) * f.x).rounded()
            let top = (CGFloat(nh - h) * f.y).rounded()
            ctx.draw(image, in: CGRect(x: left, y: CGFloat(nh) - top - CGFloat(h), width: CGFloat(w), height: CGFloat(h)))
            return ctx.makeImage()

        case .rotateByAngle(let degrees, let fill):
            let radians = degrees * .pi / 180
            let (nw, nh) = Self.rotatedSize(width: w, height: h, degrees: degrees)
            guard nw >= 1, nh >= 1, nw <= 30_000, nh <= 30_000 else { return nil }
            guard let ctx = Self.context(width: nw, height: nh, like: image) else { return nil }
            ctx.setFillColor(fill.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: nw, height: nh))
            ctx.interpolationQuality = .high
            ctx.translateBy(x: CGFloat(nw) / 2, y: CGFloat(nh) / 2)
            ctx.rotate(by: -CGFloat(radians))                 // clockwise on screen = negative in CG's y-up space
            ctx.draw(image, in: CGRect(x: -CGFloat(w) / 2, y: -CGFloat(h) / 2, width: CGFloat(w), height: CGFloat(h)))
            return ctx.makeImage()

        case .flipVertical:
            guard let ctx = Self.context(width: w, height: h, like: image) else { return nil }
            ctx.translateBy(x: 0, y: CGFloat(h))
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return ctx.makeImage()

        case .clearArea(let rect): return Self.paint(image, rect: rect, polygon: nil, color: nil)
        case .clearPolygon(let points): return Self.paint(image, rect: nil, polygon: points, color: nil)
        case .fillArea(let rect, let color): return Self.paint(image, rect: rect, polygon: nil, color: color)
        case .fillPolygon(let points, let color): return Self.paint(image, rect: nil, polygon: points, color: color)
        case .maskBackground(let mask, let fill): return Self.cutOut(image, mask: mask, fill: fill)
        }
    }

    /// The picture with an area erased (`color` nil) or painted. The area is a rectangle or an outline, in pixels from the top-left.
    private static func paint(_ image: CGImage, rect: CGRect?, polygon: [CGPoint]?, color: RGBAColor?) -> CGImage? {
        let w = image.width, h = image.height
        guard let ctx = context(width: w, height: h, like: image) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)                                  // from here on: top-left origin, like the rest of the editor
        if let color {
            ctx.setBlendMode(.normal)
            ctx.setFillColor(color.cgColor)
        } else {
            ctx.setBlendMode(.clear)
        }
        if let rect {
            let r = rect.integral.intersection(CGRect(x: 0, y: 0, width: w, height: h))
            guard !r.isNull, r.width >= 1, r.height >= 1 else { return nil }
            ctx.fill(r)
        } else if let polygon, polygon.count >= 3 {
            ctx.addLines(between: polygon)
            ctx.closePath()
            ctx.fillPath()
        } else {
            return nil
        }
        return ctx.makeImage()
    }

    /// The picture with everything outside the mask removed (or painted with `fill`).
    private static func cutOut(_ image: CGImage, mask data: Data, fill: RGBAColor) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let decoded = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        return cutOut(image, mask: decoded, fill: fill)
    }

    /// Same, with the mask already decoded. The mask is redrawn as 8-bit grey at exactly the picture's size, so it lines up
    /// whatever size it was made at.
    static func cutOut(_ image: CGImage, mask decoded: CGImage, fill: RGBAColor) -> CGImage? {
        let w = image.width, h = image.height
        guard let grey = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                   space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        grey.interpolationQuality = .high
        grey.draw(decoded, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let maskImage = grey.makeImage(),
              let ctx = context(width: w, height: h, like: image) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: w, height: h)
        if fill.alpha > 0 {
            ctx.setFillColor(fill.cgColor)
            ctx.fill(rect)
        }
        ctx.saveGState()
        ctx.clip(to: rect, mask: maskImage)
        ctx.draw(image, in: rect)
        ctx.restoreGState()
        return ctx.makeImage()
    }

    /// The canvas needed to hold a picture rotated by `degrees`.
    static func rotatedSize(width w: Int, height h: Int, degrees: Double) -> (Int, Int) {
        let radians = degrees * .pi / 180
        let c = abs(cos(radians)), sn = abs(sin(radians))
        // The small tolerance stops floating-point noise (2.0000000000000004) from adding a pixel at 90°.
        return (Int((Double(w) * c + Double(h) * sn - 1e-9).rounded(.up)),
                Int((Double(w) * sn + Double(h) * c - 1e-9).rounded(.up)))
    }

    /// How points on the old picture map onto the new one, so annotations stay on the thing they point at.
    /// Coordinates are image pixels, origin top-left.
    public func annotationTransform(imageWidth w: Int, imageHeight h: Int) -> CGAffineTransform {
        let W = CGFloat(w), H = CGFloat(h)
        switch self {
        case .crop(let rect):
            let r = rect.integral.intersection(CGRect(x: 0, y: 0, width: W, height: H))
            return r.isNull ? .identity : CGAffineTransform(translationX: -r.minX, y: -r.minY)
        case .resize(let nw, let nh):
            return CGAffineTransform(scaleX: CGFloat(nw) / max(W, 1), y: CGFloat(nh) / max(H, 1))
        case .rotate(let turns):
            switch ((turns % 4) + 4) % 4 {
            case 1: return CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: H, ty: 0)      // 90° clockwise
            case 2: return CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: W, ty: H)
            case 3: return CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: W)      // 90° counter-clockwise
            default: return .identity
            }
        case .flipHorizontal: return CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: W, ty: 0)
        case .flipVertical: return CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: H)
        case .canvasSize(let nw, let nh, let anchor, _):
            let f = anchor.fractions
            return CGAffineTransform(translationX: (CGFloat(nw - w) * f.x).rounded(), y: (CGFloat(nh - h) * f.y).rounded())
        case .clearArea, .clearPolygon, .fillArea, .fillPolygon, .maskBackground: return .identity
        case .rotateByAngle(let degrees, _):
            let (nw, nh) = Self.rotatedSize(width: w, height: h, degrees: degrees)
            return CGAffineTransform(translationX: -W / 2, y: -H / 2)
                .concatenating(CGAffineTransform(rotationAngle: CGFloat(degrees * .pi / 180)))
                .concatenating(CGAffineTransform(translationX: CGFloat(nw) / 2, y: CGFloat(nh) / 2))
        }
    }

    /// An empty 8-bit RGBA bitmap in the source image's color space (sRGB if that is not RGB).
    private static func context(width: Int, height: Int, like image: CGImage) -> CGContext? {
        let source = image.colorSpace
        let space = (source?.model == .rgb ? source : nil) ?? CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        ctx?.interpolationQuality = .none
        return ctx
    }
}
