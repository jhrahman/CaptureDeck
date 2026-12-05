import CoreGraphics
import CoreImage
import CoreModels
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The editable "what to keep" of a background removal: a grey picture the size of the photo, white where the subject stays and
/// black where it goes. The automatic result is the starting point; a brush adds to or takes away from it before it is applied.
public final class CutoutMask: @unchecked Sendable {
    public let width: Int
    public let height: Int
    private let context: CGContext
    /// How the automatic result looked, so "Start over" can return to it.
    private let original: CGImage


    /// Builds the mask from a PNG (what `BackgroundRemoval.subjectMask` makes), scaled to `width` × `height`.
    public init?(png: Data, width: Int, height: Int) {
        guard width > 0, height > 0, let source = CGImageSourceCreateWithData(png as CFData, nil),
              let decoded = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(decoded, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let snapshot = context.makeImage() else { return nil }
        (self.width, self.height, self.context, self.original) = (width, height, context, snapshot)
        context.setLineCap(.round)
        context.setLineJoin(.round)
    }

    /// A mask to build by hand: nothing kept, or just `selection` kept when there is one (so an Area or Lasso outline becomes the cut-out).
    public init?(width: Int, height: Int, keeping selection: EditorSelection?) {
        guard width > 0, height > 0,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if let selection {
            context.setFillColor(gray: 1, alpha: 1)
            let h = CGFloat(height)
            switch selection {
            case .rect(let r): context.fill(CGRect(x: r.minX, y: h - r.maxY, width: r.width, height: r.height))
            case .freehand(let points):
                if let first = points.first {
                    context.move(to: CGPoint(x: first.x, y: h - first.y))
                    for p in points.dropFirst() { context.addLine(to: CGPoint(x: p.x, y: h - p.y)) }
                    context.closePath()
                    context.fillPath()
                }
            }
        }
        guard let snapshot = context.makeImage() else { return nil }
        (self.width, self.height, self.context, self.original) = (width, height, context, snapshot)
        context.setLineCap(.round)
        context.setLineJoin(.round)
    }

    /// Paints along a stroke. Points are picture pixels from the top-left. `keep` adds to the subject; otherwise it is taken away.
    public func paint(from: CGPoint, to: CGPoint, diameter: CGFloat, keep: Bool) {
        context.setStrokeColor(gray: keep ? 1 : 0, alpha: 1)
        context.setLineWidth(max(diameter, 1))
        // The mask context is y-up; the picture's points are y-down.
        let h = CGFloat(height)
        context.move(to: CGPoint(x: from.x, y: h - from.y))
        context.addLine(to: CGPoint(x: to.x, y: h - to.y))
        context.strokePath()
    }

    /// Puts the mask back to what the automatic detection found.
    public func reset() {
        context.setBlendMode(.copy)
        context.draw(original, in: CGRect(x: 0, y: 0, width: width, height: height))
        context.setBlendMode(.normal)
    }

    /// The fraction of the picture that is kept (0...1), for telling "nothing left" from "all of it".
    public var keptFraction: Double {
        guard let data = context.data else { return 0 }
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        let rowBytes = context.bytesPerRow
        var sum = 0
        var count = 0
        for y in stride(from: 0, to: height, by: 4) { for x in stride(from: 0, to: width, by: 4) { sum += Int(bytes[y * rowBytes + x]); count += 1 } }
        return count == 0 ? 0 : Double(sum) / Double(count * 255)
    }

    /// A frozen copy of the mask as it is now. Safe to hand to another thread while painting goes on.
    public func snapshot() -> CGImage? { context.makeImage() }

    /// `raw` with its edge moved by `shift` pixels (negative shrinks the subject, which removes a halo of old background; positive
    /// grows it) and softened by `feather` pixels of blur (0 = hard edge).
    public static func softened(_ raw: CGImage, feather: Int, shift: Int = 0) -> CGImage {
        guard feather > 0 || shift != 0 else { return raw }
        var input = CIImage(cgImage: raw)
        let extent = input.extent
        if shift != 0, let morph = CIFilter(name: shift < 0 ? "CIMorphologyMinimum" : "CIMorphologyMaximum") {
            morph.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
            morph.setValue(Double(abs(shift)), forKey: kCIInputRadiusKey)
            if let out = morph.outputImage?.cropped(to: extent) { input = out }
        }
        if feather > 0, let blur = CIFilter(name: "CIGaussianBlur") {
            blur.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
            blur.setValue(Double(feather), forKey: kCIInputRadiusKey)
            if let out = blur.outputImage?.cropped(to: extent) { input = out }
        }
        return SharedCoreImage.context.createCGImage(input, from: extent, format: .L8, colorSpace: CGColorSpaceCreateDeviceGray()) ?? raw
    }

    /// The photo cut out with a frozen mask: what the preview and the final result show.
    public static func render(photo: CGImage, mask raw: CGImage, fill: RGBAColor, feather: Int, shift: Int = 0) -> CGImage? {
        ImageOperation.cutOut(photo, mask: softened(raw, feather: feather, shift: shift), fill: fill)
    }

    public func image(feather: Int, shift: Int = 0) -> CGImage? { snapshot().map { Self.softened($0, feather: feather, shift: shift) } }

    public func apply(to photo: CGImage, fill: RGBAColor, feather: Int, shift: Int = 0) -> CGImage? {
        snapshot().flatMap { Self.render(photo: photo, mask: $0, fill: fill, feather: feather, shift: shift) }
    }

    /// The mask as PNG data, for the `maskBackground` operation.
    public func pngData(feather: Int, shift: Int = 0) -> Data? {
        guard let mask = image(feather: feather, shift: shift) else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, mask, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}

/// A cut-out picture that can be patched in place. While a brush stroke is going, only the small area under the brush is redrawn,
/// so the preview keeps up with the pointer however large the photo is. (Soft edges are added when the stroke ends.)
public final class LivePreview: @unchecked Sendable {
    private let context: CGContext
    private let photo: CGImage
    private let fill: RGBAColor
    private let width: Int
    private let height: Int

    /// Composes the whole picture once from the photo and a hard-edged mask.
    public init?(photo: CGImage, mask: CGImage, fill: RGBAColor) {
        let space = (photo.colorSpace?.model == .rgb ? photo.colorSpace : nil) ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(data: nil, width: photo.width, height: photo.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.interpolationQuality = .none
        (self.context, self.photo, self.fill, width, height) = (context, photo, fill, photo.width, photo.height)
        _ = update(mask: mask, dirty: CGRect(x: 0, y: 0, width: width, height: height))
    }

    /// Redraws `dirty` (picture pixels, from the top-left) from the current mask and returns the whole picture.
    public func update(mask: CGImage, dirty: CGRect) -> CGImage? {
        let full = CGRect(x: 0, y: 0, width: width, height: height)
        let area = dirty.integral.intersection(full)
        guard !area.isNull, !area.isEmpty else { return context.makeImage() }
        let flipped = CGRect(x: area.minX, y: CGFloat(height) - area.maxY, width: area.width, height: area.height)
        context.saveGState()
        context.clip(to: flipped)
        context.clear(flipped)
        if fill.alpha > 0 { context.setFillColor(fill.cgColor); context.fill(flipped) }
        context.clip(to: full, mask: mask)
        context.draw(photo, in: full)
        context.restoreGState()
        return context.makeImage()
    }
}
