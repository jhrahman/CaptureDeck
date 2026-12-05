import CoreGraphics
import Foundation

/// Fills a region with what should be behind it, worked out from the pixels just outside it. Good for removing text, icons and
/// small objects from flat or gradient backgrounds (most screenshots): each side of the region is read, noise on it is removed,
/// and the inside is blended smoothly from the four sides (a Coons patch), so gradients carry on across the gap.
public enum SmartFill {
    private typealias Pixel = SIMD4<Float>

    /// The pixels for `rect`, exactly the area `PixelEffects.region(_:in:)` gives. Nil when the rectangle is outside the picture.
    public static func fill(_ image: CGImage, rect: CGRect) -> CGImage? {
        guard let r = PixelEffects.region(rect, in: image) else { return nil }
        let key = Key(rect: r)
        if let cached = cache.value(for: key, picture: image) { return cached }
        guard let result = compute(image, region: r) else { return nil }
        cache.store(result, for: key, picture: image)
        return result
    }

    /// Draws the fill of `rect` into `context` (image pixels, y down).
    static func draw(rect: CGRect, backdrop: CGImage, in context: CGContext) {
        guard let r = PixelEffects.region(rect, in: backdrop), let filled = fill(backdrop, rect: r) else { return }
        context.saveGState()
        context.translateBy(x: r.minX, y: r.maxY)
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .none
        context.draw(filled, in: CGRect(x: 0, y: 0, width: r.width, height: r.height))
        context.restoreGState()
    }

    /// Fills whatever the current clip (a brush stroke) covers, from the pixels around the clip's bounding box.
    static func drawThroughClip(backdrop: CGImage, in context: CGContext) {
        let box = context.boundingBoxOfClipPath.insetBy(dx: -1, dy: -1)
        draw(rect: box, backdrop: backdrop, in: context)
    }

    // MARK: The fill

    private static func compute(_ image: CGImage, region r: CGRect) -> CGImage? {
        let w = Int(r.width), h = Int(r.height)
        let full = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        // Read a frame two pixels wide around the region (as far as the picture goes).
        let frame = r.insetBy(dx: -2, dy: -2).intersection(full)
        guard let crop = image.cropping(to: frame) else { return nil }
        let fw = crop.width, fh = crop.height
        var raw = [UInt8](repeating: 0, count: fw * fh * 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let reader = CGContext(data: &raw, width: fw, height: fh, bitsPerComponent: 8, bytesPerRow: fw * 4, space: space,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        reader.draw(crop, in: CGRect(x: 0, y: 0, width: fw, height: fh))

        let ox = Int(r.minX - frame.minX), oy = Int(r.minY - frame.minY)        // where the region starts inside the frame
        func pixel(_ x: Int, _ y: Int) -> Pixel {
            let i = (y * fw + x) * 4
            return Pixel(Float(raw[i]), Float(raw[i + 1]), Float(raw[i + 2]), Float(raw[i + 3]))
        }
        let hasTop = ox >= 0 && oy >= 1, hasBottom = oy + h < fh, hasLeft = ox >= 1, hasRight = ox + w < fw

        /// A side of the region, read one and two pixels outside it, then cleaned of specks.
        func side(count: Int, available: Bool, at: (Int, Int) -> (Int, Int)) -> [Pixel]? {
            guard available else { return nil }
            var line: [Pixel] = []
            line.reserveCapacity(count)
            for k in 0..<count {
                let (x1, y1) = at(k, 1), (x2, y2) = at(k, 2)
                let near = pixel(x1, y1)
                if x2 >= 0, y2 >= 0, x2 < fw, y2 < fh { line.append((near + pixel(x2, y2)) / 2) } else { line.append(near) }
            }
            return medianFiltered(line, radius: 3)
        }
        var top = side(count: w, available: hasTop) { k, d in (ox + k, oy - d) }
        var bottom = side(count: w, available: hasBottom) { k, d in (ox + k, min(oy + h - 1 + d, fh - 1)) }
        var left = side(count: h, available: hasLeft) { k, d in (ox - d, oy + k) }
        var right = side(count: h, available: hasRight) { k, d in (min(ox + w - 1 + d, fw - 1), oy + k) }

        // A side the picture does not have (the region touches the edge) borrows the opposite one, or a blend of the other two.
        if top == nil { top = bottom }
        if bottom == nil { bottom = top }
        if left == nil { left = right }
        if right == nil { right = left }
        if top == nil || bottom == nil {
            guard let l = left, let rr = right else { return flat(width: w, height: h, color: average(of: raw)) }
            let blend = (0..<w).map { x -> Pixel in
                let u = Float(x) / Float(max(w - 1, 1))
                return (l.first ?? .zero) * (1 - u) + (rr.first ?? .zero) * u
            }
            top = blend; bottom = blend
        }
        if left == nil || right == nil {
            guard let t = top, let b = bottom else { return flat(width: w, height: h, color: average(of: raw)) }
            let blend = (0..<h).map { y -> Pixel in
                let v = Float(y) / Float(max(h - 1, 1))
                return (t.first ?? .zero) * (1 - v) + (b.first ?? .zero) * v
            }
            left = blend; right = blend
        }
        guard let T = top, let B = bottom, let L = left, let R = right else { return nil }

        let tl = (T[0] + L[0]) / 2, tr = (T[w - 1] + R[0]) / 2
        let bl = (B[0] + L[h - 1]) / 2, br = (B[w - 1] + R[h - 1]) / 2
        var out = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h {
            let v = (Float(y) + 0.5) / Float(h)
            for x in 0..<w {
                let u = (Float(x) + 0.5) / Float(w)
                var c = T[x] * (1 - v) + B[x] * v + L[y] * (1 - u) + R[y] * u
                c -= tl * ((1 - u) * (1 - v)) + tr * (u * (1 - v)) + bl * ((1 - u) * v) + br * (u * v)
                let i = (y * w + x) * 4
                let a = min(max(c.w, 0), 255)
                out[i + 3] = UInt8(a.rounded())
                // Premultiplied colour can never be brighter than its alpha.
                out[i] = UInt8(min(max(c.x, 0), a).rounded())
                out[i + 1] = UInt8(min(max(c.y, 0), a).rounded())
                out[i + 2] = UInt8(min(max(c.z, 0), a).rounded())
            }
        }
        return makeImage(from: out, width: w, height: h)
    }

    /// Each value replaced by the middle one of its neighbours, per channel: single specks (the edge of a letter) disappear.
    private static func medianFiltered(_ line: [Pixel], radius: Int) -> [Pixel] {
        guard line.count > 2 else { return line }
        var result = line
        for i in 0..<line.count {
            let lo = max(0, i - radius), hi = min(line.count - 1, i + radius)
            var channels = [[Float]](repeating: [], count: 4)
            for j in lo...hi { for c in 0..<4 { channels[c].append(line[j][c]) } }
            for c in 0..<4 { channels[c].sort(); result[i][c] = channels[c][channels[c].count / 2] }
        }
        return result
    }

    private static func average(of raw: [UInt8]) -> Pixel {
        var sum = Pixel.zero
        let count = raw.count / 4
        guard count > 0 else { return Pixel(0, 0, 0, 255) }
        for i in 0..<count { sum += Pixel(Float(raw[i * 4]), Float(raw[i * 4 + 1]), Float(raw[i * 4 + 2]), Float(raw[i * 4 + 3])) }
        return sum / Float(count)
    }

    private static func flat(width: Int, height: Int, color: Pixel) -> CGImage? {
        var out = [UInt8](repeating: 0, count: width * height * 4)
        for i in 0..<(width * height) { for c in 0..<4 { out[i * 4 + c] = UInt8(min(max(color[c], 0), 255).rounded()) } }
        return makeImage(from: out, width: width, height: height)
    }

    private static func makeImage(from bytes: [UInt8], width: Int, height: Int) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    // MARK: Cache (same idea as the blur cache: it belongs to one picture at a time)

    private struct Key: Hashable {
        let x: Int, y: Int, w: Int, h: Int
        init(rect: CGRect) { (x, y, w, h) = (Int(rect.minX), Int(rect.minY), Int(rect.width), Int(rect.height)) }
    }

    private final class Cache: @unchecked Sendable {
        private let lock = NSLock()
        private var picture: CGImage?
        private var items: [Key: CGImage] = [:]
        private var order: [Key] = []
        private let limit = 24

        func value(for key: Key, picture: CGImage) -> CGImage? {
            lock.lock(); defer { lock.unlock() }
            guard self.picture === picture else { return nil }
            return items[key]
        }

        func store(_ value: CGImage, for key: Key, picture: CGImage) {
            lock.lock(); defer { lock.unlock() }
            if self.picture !== picture { self.picture = picture; items = [:]; order = [] }
            items[key] = value
            order.removeAll { $0 == key }
            order.append(key)
            while order.count > limit { items[order.removeFirst()] = nil }
        }
    }
    private static let cache = Cache()
}

/// Erases the picture inside the rectangle by filling it with the surrounding background.
public struct SmartEraseShape: BackdropAnnotationShape, Codable, Equatable {
    public static let typeID = "smartErase"
    public var rect: CGRect

    public init(rect: CGRect) { self.rect = rect.standardized }
    public var geometryBounds: CGRect { rect }

    public func draw(in context: CGContext, style: AnnotationStyle, backdrop: CGImage) {
        SmartFill.draw(rect: rect, backdrop: backdrop, in: context)
    }

    public func hitTest(_ point: CGPoint, style: AnnotationStyle, tolerance: CGFloat) -> Bool {
        rect.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
    }

    public func applying(_ transform: CGAffineTransform) -> any AnnotationShape {
        let r = rect.applying(transform)
        return SmartEraseShape(rect: CGRect(x: (r.minX * 1000).rounded() / 1000, y: (r.minY * 1000).rounded() / 1000,
                                            width: (r.width * 1000).rounded() / 1000, height: (r.height * 1000).rounded() / 1000))
    }

    public func payload() throws -> Data { try AnnotationJSON.encode(self) }
}
