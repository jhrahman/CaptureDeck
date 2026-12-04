import CoreGraphics
import CoreImage
import Foundation

/// Whole-picture colour and sharpness changes (the Adjust panel). They are kept apart from the pixels, so they stay editable
/// until the picture is saved or copied.
public struct ImageAdjustments: Codable, Equatable, Sendable {
    /// -100...100
    public var brightness: Int
    /// -100...100
    public var contrast: Int
    /// -100...100 (-100 is black and white)
    public var saturation: Int
    /// 0...100
    public var sharpness: Int
    public var invert: Bool

    public init(brightness: Int = 0, contrast: Int = 0, saturation: Int = 0, sharpness: Int = 0, invert: Bool = false) {
        self.brightness = min(max(brightness, -100), 100)
        self.contrast = min(max(contrast, -100), 100)
        self.saturation = min(max(saturation, -100), 100)
        self.sharpness = min(max(sharpness, 0), 100)
        self.invert = invert
    }

    public static let none = ImageAdjustments()

    public var isIdentity: Bool { self == .none }

    public struct Preset: Sendable, Identifiable, Equatable {
        public let name: String
        public let values: ImageAdjustments
        public var id: String { name }
    }

    public static let presets: [Preset] = [
        Preset(name: "Original", values: .none),
        Preset(name: "Vivid", values: ImageAdjustments(contrast: 15, saturation: 35, sharpness: 20)),
        Preset(name: "Mono", values: ImageAdjustments(contrast: 10, saturation: -100)),
        Preset(name: "Warm", values: ImageAdjustments(brightness: 8, contrast: 5, saturation: 12)),
    ]

    /// The preset these values are exactly, if any (so its chip can show as chosen).
    public var matchingPreset: Preset? { Self.presets.first { $0.values == self } }


    /// The picture with the adjustments applied. Returns the picture itself when there is nothing to do.
    public func apply(to image: CGImage) -> CGImage {
        guard !isIdentity else { return image }
        var ci = CIImage(cgImage: image)
        let extent = ci.extent

        if brightness != 0 || contrast != 0 || saturation != 0, let filter = CIFilter(name: "CIColorControls") {
            filter.setValue(ci, forKey: kCIInputImageKey)
            filter.setValue(Double(brightness) / 200, forKey: kCIInputBrightnessKey)
            filter.setValue(1 + Double(contrast) / 100, forKey: kCIInputContrastKey)
            filter.setValue(1 + Double(saturation) / 100, forKey: kCIInputSaturationKey)
            ci = filter.outputImage ?? ci
        }
        if sharpness > 0, let filter = CIFilter(name: "CISharpenLuminance") {
            filter.setValue(ci, forKey: kCIInputImageKey)
            filter.setValue(Double(sharpness) / 100 * 1.6, forKey: kCIInputSharpnessKey)
            ci = filter.outputImage ?? ci
        }
        if invert, let filter = CIFilter(name: "CIColorInvert") {
            // Invert the colours, not the transparency: a see-through corner must stay see-through.
            filter.setValue(ci.unpremultiplyingAlpha(), forKey: kCIInputImageKey)
            ci = (filter.outputImage ?? ci).premultiplyingAlpha()
        }
        let space = (image.colorSpace?.model == .rgb ? image.colorSpace : nil) ?? CGColorSpace(name: CGColorSpace.sRGB)!
        return SharedCoreImage.context.createCGImage(ci.cropped(to: extent), from: extent, format: .BGRA8, colorSpace: space) ?? image
    }
}
