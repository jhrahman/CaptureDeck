import AVFoundation
import CoreGraphics
import CryptoKit
import Foundation
import ImageIO

/// A picture used as a clip is shown as a tiny one-second video of it, made once and kept in the caches folder. From then on it plays,
/// cuts and exports like any other video, and the picture file itself is only read.
public enum StillClip {
    public static let frameRate = 30
    /// H.264 players cannot be relied on beyond this.
    static let longestSide = 3840.0

    static var folder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("CaptureDeck/studio-stills", isDirectory: true)
    }

    /// The video for the picture at `source`, drawing it first if the picture is new or has changed.
    public static func video(for source: URL) async throws -> URL {
        let changed = (try? source.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970 ?? 0
        let key = SHA256.hash(data: Data("\(source.standardizedFileURL.path)|\(changed)".utf8)).prefix(10).map { String(format: "%02x", $0) }.joined()
        let url = folder.appendingPathComponent("\(key).mp4")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        guard let image = load(source) else { throw StudioError.failed("\(source.lastPathComponent) could not be read as a picture.") }
        try await write(image, to: url)
        return url
    }

    /// A black clip, shown in place of a file that cannot be found.
    public static func black() async throws -> URL {
        let url = folder.appendingPathComponent("black.mp4")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        guard let context = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let image = context.makeImage() else { throw StudioError.failed("A clip could not be drawn.") }
        try await write(image, to: url)
        return url
    }

    /// The size of the picture as it is shown (its orientation applied), without decoding it.
    public static func size(of source: URL) -> CGSize? {
        guard let file = CGImageSourceCreateWithURL(source as CFURL, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(file, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Double, let height = info[kCGImagePropertyPixelHeight] as? Double else { return nil }
        let sideways = (info[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        return sideways ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }

    private static func load(_ source: URL) -> CGImage? {
        guard let file = CGImageSourceCreateWithURL(source as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(file, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: longestSide,
        ] as CFDictionary)
    }

    private static func write(_ image: CGImage, to url: URL) async throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let width = max(16, image.width & ~1), height = max(16, image.height & ~1)
        let partial = url.deletingLastPathComponent().appendingPathComponent("\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: partial) }
        let writer = try AVAssetWriter(outputURL: partial, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: max(4_000_000, width * height * 8), AVVideoMaxKeyFrameIntervalKey: 1,
                                              AVVideoAllowFrameReorderingKey: false],
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        guard writer.canAdd(input) else { throw StudioError.failed("The picture could not be prepared.") }
        writer.add(input)
        // The picture is drawn once, into a buffer of our own, and that one buffer is given for every frame.
        let buffer = try draw(image, width: width, height: height)
        guard writer.startWriting() else { throw StudioError.failed(writer.error?.localizedDescription ?? "The picture could not be prepared.") }
        writer.startSession(atSourceTime: .zero)
        for index in 0..<frameRate {
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing else { break }
                try await Task.sleep(nanoseconds: 2_000_000)
            }
            guard writer.status == .writing, adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: CMTimeScale(frameRate))) else {
                writer.cancelWriting()
                throw StudioError.failed(writer.error?.localizedDescription ?? "The picture could not be prepared.")
            }
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: 1, timescale: 1))
        await writer.finishWriting()
        guard writer.status == .completed else { throw StudioError.failed(writer.error?.localizedDescription ?? "The picture could not be prepared.") }
        if !FileManager.default.fileExists(atPath: url.path) { try FileManager.default.moveItem(at: partial, to: url) }
    }

    private static func draw(_ image: CGImage, width: Int, height: Int) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferCGBitmapContextCompatibilityKey: true] as CFDictionary, &buffer)
        guard let buffer else { throw StudioError.failed("The picture could not be prepared.") }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {
            throw StudioError.failed("The picture could not be prepared.")
        }
        // See-through parts of a picture show as black.
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return buffer
    }
}
