import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

public enum BackgroundRemovalError: Error, Equatable {
    case unsupported
    case noSubject
    case failed
}

/// Finds the main subject of a photo so the rest can be cut away. Runs on this Mac with Vision: nothing is uploaded.
public enum BackgroundRemoval {
    /// Whether this Mac's system can do it (it needs macOS 14).
    public static var isAvailable: Bool {
        if #available(macOS 14, *) { return true }
        return false
    }

    /// A grey mask the size of `image`: white where the subject is, black elsewhere, as PNG data.
    /// Slow (a moment): call it off the main thread.
    public static func subjectMask(of image: CGImage) throws -> Data {
        guard #available(macOS 14, *) else { throw BackgroundRemovalError.unsupported }
        let request = VNGenerateForegroundInstanceMaskRequest()
        // Groups of people are where the subject request is weakest, so people are also found by a request made for them,
        // and the two results are combined.
        let people = VNGeneratePersonSegmentationRequest()
        people.qualityLevel = .accurate
        people.outputPixelFormat = kCVPixelFormatType_OneComponent8
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do { try VisionGate.perform { try handler.perform([request, people]) } } catch { throw BackgroundRemovalError.failed }

        let size = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        var layers: [CIImage] = []
        if let result = request.results?.first, !result.allInstances.isEmpty,
           let buffer = try? result.generateScaledMaskForImage(forInstances: result.allInstances, from: handler) {
            layers.append(CIImage(cvPixelBuffer: buffer))
        }
        if let found = people.results?.first?.pixelBuffer {
            let ci = CIImage(cvPixelBuffer: found)
            let scaled = ci.transformed(by: CGAffineTransform(scaleX: size.width / ci.extent.width, y: size.height / ci.extent.height))
            // Ignore a person result that found next to nothing (no people in the picture).
            if Self.coverage(of: scaled, in: size) > 0.004 { layers.append(scaled) }
        }
        guard var ci = layers.first else { throw BackgroundRemovalError.noSubject }
        for layer in layers.dropFirst() {
            ci = ci.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: layer])
        }
        ci = ci.cropped(to: size)

        // The mask comes back as a one-channel picture of the same size; save it as an ordinary grey PNG.
        let space = CGColorSpaceCreateDeviceGray()
        guard var grey = SharedCoreImage.context.createCGImage(ci, from: size, format: .L8, colorSpace: space) else { throw BackgroundRemovalError.failed }
        // Vision's edge is soft: snap it to the photo's real edge (falls back to the original mask if that fails).
        if let refined = EdgeRefiner.refine(mask: grey, guide: image) { grey = refined }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { throw BackgroundRemovalError.failed }
        CGImageDestinationAddImage(destination, grey, nil)
        guard CGImageDestinationFinalize(destination) else { throw BackgroundRemovalError.failed }
        return data as Data
    }

    /// The share of the picture a mask covers, judged on a tiny copy.
    private static func coverage(of mask: CIImage, in size: CGRect) -> Double {
        let small = mask.transformed(by: CGAffineTransform(scaleX: 32 / size.width, y: 32 / size.height))
        guard let image = SharedCoreImage.context.createCGImage(small, from: CGRect(x: 0, y: 0, width: 32, height: 32), format: .L8,
                                                                colorSpace: CGColorSpaceCreateDeviceGray()),
              let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return 0 }
        var sum = 0
        for row in 0..<32 { for column in 0..<32 { sum += Int(bytes[row * image.bytesPerRow + column]) } }
        return Double(sum) / (1024 * 255)
    }
}
