import CoreImage
import Foundation

/// A ready-made colour look.
public enum ColorFilter: String, Codable, CaseIterable, Sendable {
    case none, mono, noir, warm, cool, vivid, fade, chrome, instant, sepia
    public var title: String { self == .none ? "None" : rawValue.capitalized }
}

/// Colour and focus adjustments of a clip. Every value is 0 when untouched.
public struct ClipColors: Codable, Equatable, Sendable {
    /// All -1...1 except where noted.
    public var exposure = 0.0, brightness = 0.0, contrast = 0.0, saturation = 0.0, vibrance = 0.0
    public var temperature = 0.0, tint = 0.0, highlights = 0.0, shadows = 0.0
    /// 0...1.
    public var vignette = 0.0, sharpen = 0.0, blur = 0.0
    public var filter = ColorFilter.none
    /// How strongly the filter is applied, 0...1.
    public var strength = 1.0

    public init() {}

    private enum CodingKeys: String, CodingKey { case exposure, brightness, contrast, saturation, vibrance, temperature, tint, highlights, shadows, vignette, sharpen, blur, filter, strength }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func value(_ key: CodingKeys, _ fallback: Double = 0) throws -> Double { try c.decodeIfPresent(Double.self, forKey: key) ?? fallback }
        exposure = try value(.exposure); brightness = try value(.brightness); contrast = try value(.contrast); saturation = try value(.saturation)
        vibrance = try value(.vibrance); temperature = try value(.temperature); tint = try value(.tint); highlights = try value(.highlights)
        shadows = try value(.shadows); vignette = try value(.vignette); sharpen = try value(.sharpen); blur = try value(.blur)
        filter = try c.decodeIfPresent(ColorFilter.self, forKey: .filter) ?? .none
        strength = try value(.strength, 1)
    }

    public var isNeutral: Bool {
        var copy = self; copy.strength = 1
        return copy == ClipColors()
    }

    public var tidied: ClipColors {
        var c = self
        func both(_ v: Double) -> Double { min(max(v, -1), 1) }
        func one(_ v: Double) -> Double { min(max(v, 0), 1) }
        c.exposure = both(exposure); c.brightness = both(brightness); c.contrast = both(contrast); c.saturation = both(saturation)
        c.vibrance = both(vibrance); c.temperature = both(temperature); c.tint = both(tint); c.highlights = both(highlights); c.shadows = both(shadows)
        c.vignette = one(vignette); c.sharpen = one(sharpen); c.blur = one(blur); c.strength = one(strength)
        return c
    }

    /// `image` with the adjustments made. A neutral setting returns the image itself, so untouched colours stay exactly as they were.
    public func apply(to image: CIImage) -> CIImage {
        if isNeutral { return image }
        let extent = image.extent
        guard extent.width >= 1, extent.height >= 1, !extent.isInfinite else { return image }
        var out = image
        if filter != .none, strength > 0 {
            let full = Self.filtered(out, filter)
            if strength >= 1 { out = full }
            else {
                // A mix of the two: the filtered picture at part opacity over the original.
                out = full.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: strength)]).composited(over: out)
            }
        }
        if exposure != 0 { out = out.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: exposure * 2]) }
        if brightness != 0 || contrast != 0 || saturation != 0 {
            out = out.applyingFilter("CIColorControls", parameters: [kCIInputBrightnessKey: brightness * 0.35, kCIInputContrastKey: 1 + contrast * 0.5,
                                                                     kCIInputSaturationKey: 1 + saturation])
        }
        if vibrance != 0 { out = out.applyingFilter("CIVibrance", parameters: ["inputAmount": vibrance]) }
        if temperature != 0 || tint != 0 {
            out = out.applyingFilter("CITemperatureAndTint", parameters: ["inputNeutral": CIVector(x: 6500 + temperature * 2500, y: tint * 100),
                                                                          "inputTargetNeutral": CIVector(x: 6500, y: 0)])
        }
        if highlights != 0 || shadows != 0 {
            out = out.applyingFilter("CIHighlightShadowAdjust", parameters: ["inputHighlightAmount": 1 + min(highlights, 0) * 0.7 + max(highlights, 0) * 0.3,
                                                                             "inputShadowAmount": shadows * 0.8])
        }
        if sharpen > 0 { out = out.clampedToExtent().applyingFilter("CISharpenLuminance", parameters: [kCIInputSharpnessKey: sharpen * 1.5, kCIInputRadiusKey: 2]) }
        if blur > 0 { out = out.clampedToExtent().applyingGaussianBlur(sigma: blur * Double(max(extent.width, extent.height)) / 50) }
        if vignette > 0 {
            out = out.applyingFilter("CIVignetteEffect", parameters: [kCIInputCenterKey: CIVector(x: extent.midX, y: extent.midY),
                                                                      kCIInputRadiusKey: Double(max(extent.width, extent.height)) * 0.55,
                                                                      kCIInputIntensityKey: vignette, "inputFalloff": 0.5])
        }
        return out.cropped(to: extent)
    }

    public static func filtered(_ image: CIImage, _ filter: ColorFilter) -> CIImage {
        switch filter {
        case .none: image
        case .mono: image.applyingFilter("CIPhotoEffectMono")
        case .noir: image.applyingFilter("CIPhotoEffectNoir")
        case .warm: image.applyingFilter("CITemperatureAndTint", parameters: ["inputNeutral": CIVector(x: 8200, y: 0), "inputTargetNeutral": CIVector(x: 6500, y: 0)])
        case .cool: image.applyingFilter("CITemperatureAndTint", parameters: ["inputNeutral": CIVector(x: 5000, y: 0), "inputTargetNeutral": CIVector(x: 6500, y: 0)])
        case .vivid: image.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.35, kCIInputContrastKey: 1.08])
        case .fade: image.applyingFilter("CIPhotoEffectFade")
        case .chrome: image.applyingFilter("CIPhotoEffectChrome")
        case .instant: image.applyingFilter("CIPhotoEffectInstant")
        case .sepia: image.applyingFilter("CISepiaTone", parameters: [kCIInputIntensityKey: 1.0])
        }
    }
}
