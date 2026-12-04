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

    /// `raw` with soft edges: `feather` pixels of blur (0 = hard edge).
    public static func softened(_ raw: CGImage, feather: Int) -> CGImage {
        guard feather > 0 else { return raw }
        let input = CIImage(cgImage: raw)
        guard let filter = CIFilter(name: "CIGaussianBlur") else { return raw }
        filter.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
        filter.setValue(Double(feather), forKey: kCIInputRadiusKey)
        guard let output = filter.outputImage?.cropped(to: input.extent) else { return raw }
        return SharedCoreImage.context.createCGImage(output, from: input.extent, format: .L8, colorSpace: CGColorSpaceCreateDeviceGray()) ?? raw
    }

    /// The photo cut out with a frozen mask: what the preview and the final result show.
    public static func render(photo: CGImage, mask raw: CGImage, fill: RGBAColor, feather: Int) -> CGImage? {
        ImageOperation.cutOut(photo, mask: softened(raw, feather: feather), fill: fill)
    }

    public func image(feather: Int) -> CGImage? { snapshot().map { Self.softened($0, feather: feather) } }

    public func apply(to photo: CGImage, fill: RGBAColor, feather: Int) -> CGImage? {
        snapshot().flatMap { Self.render(photo: photo, mask: $0, fill: fill, feather: feather) }
    }

    /// The mask as PNG data, for the `maskBackground` operation.
    public func pngData(feather: Int) -> Data? {
        guard let mask = image(feather: feather) else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, mask, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
