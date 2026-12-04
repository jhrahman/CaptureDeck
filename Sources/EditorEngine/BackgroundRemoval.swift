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
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do { try VisionGate.perform { try handler.perform([request]) } } catch { throw BackgroundRemovalError.failed }
        guard let result = request.results?.first, !result.allInstances.isEmpty else { throw BackgroundRemovalError.noSubject }
        let buffer: CVPixelBuffer
        do { buffer = try result.generateScaledMaskForImage(forInstances: result.allInstances, from: handler) }
        catch { throw BackgroundRemovalError.failed }

        // The mask comes back as a one-channel picture of the same size; save it as an ordinary grey PNG.
        let ci = CIImage(cvPixelBuffer: buffer)
        let space = CGColorSpaceCreateDeviceGray()
        guard let grey = SharedCoreImage.context.createCGImage(ci, from: ci.extent, format: .L8, colorSpace: space) else { throw BackgroundRemovalError.failed }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { throw BackgroundRemovalError.failed }
        CGImageDestinationAddImage(destination, grey, nil)
        guard CGImageDestinationFinalize(destination) else { throw BackgroundRemovalError.failed }
        return data as Data
    }
}
