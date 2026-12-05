import AVFoundation
import CoreGraphics
import Foundation

/// A short clip drawn in code, so the Studio can be tried without any recording and ships with no media files.
/// It shows a window on a moving gradient, text being typed, a pointer that travels and clicks. Also used as test footage.
public enum DemoClip {
    public static let size = CGSize(width: 960, height: 540)
    public static let frameRate = 30
    /// The moments the pointer clicks, in seconds.
    public static let clicks: [Double] = [1.6, 3.4, 5.2]

    /// Where a finished copy is kept, so it is drawn only once.
    public static var cachedURL: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CaptureDeck", isDirectory: true).appendingPathComponent("studio-demo-v1.mp4")
    }

    /// The cached clip, drawing it first if needed.
    public static func ensureCached(seconds: Double = 7) async throws -> URL {
        let url = cachedURL
        if let asset = Optional(AVURLAsset(url: url)), FileManager.default.fileExists(atPath: url.path),
           let length = try? await asset.load(.duration).seconds, length > seconds - 0.5 { return url }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try await generate(to: url, seconds: seconds)
        return url
    }

    public static func generate(to url: URL, seconds: Double = 7) async throws {
        try? FileManager.default.removeItem(at: url)
        let width = Int(size.width), height = Int(size.height)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 2_500_000, AVVideoMaxKeyFrameIntervalKey: frameRate],
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        guard writer.canAdd(input) else { throw StudioError.failed("The demo clip could not be created.") }
        writer.add(input)
        guard writer.startWriting() else { throw StudioError.failed(writer.error?.localizedDescription ?? "The demo clip could not be created.") }
        writer.startSession(atSourceTime: .zero)

        let total = Int(seconds * Double(frameRate))
        let feeder = Feeder(input: input, adaptor: adaptor, total: total, width: width, height: height)
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            input.requestMediaDataWhenReady(on: DispatchQueue(label: "capturedeck.democlip")) {
                if feeder.pump() { input.markAsFinished(); done.resume() }
            }
        }
        await writer.finishWriting()
        guard writer.status == .completed else { throw StudioError.failed(writer.error?.localizedDescription ?? "The demo clip could not be created.") }
    }

    private final class Feeder: @unchecked Sendable {
        let input: AVAssetWriterInput, adaptor: AVAssetWriterInputPixelBufferAdaptor
        let total: Int, width: Int, height: Int
        var index = 0
        init(input: AVAssetWriterInput, adaptor: AVAssetWriterInputPixelBufferAdaptor, total: Int, width: Int, height: Int) {
            self.input = input; self.adaptor = adaptor; self.total = total; self.width = width; self.height = height
        }

        /// Returns true when every frame has been given.
        func pump() -> Bool {
            while input.isReadyForMoreMediaData, index < total {
                guard let pool = adaptor.pixelBufferPool else { return true }
                var buffer: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
                guard let buffer else { return true }
                CVPixelBufferLockBaseAddress(buffer, [])
                if let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8,
                                           bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                           bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
                    DemoClip.draw(context, time: Double(index) / Double(DemoClip.frameRate), width: CGFloat(width), height: CGFloat(height))
                }
                CVPixelBufferUnlockBaseAddress(buffer, [])
                adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: CMTimeScale(DemoClip.frameRate)))
                index += 1
            }
            return index >= total
        }
    }

    /// Where the pointer is at `time`: it glides between points, resting on each click.
    static func pointer(at time: Double, width: CGFloat, height: CGFloat) -> CGPoint {
        let stops: [(t: Double, x: CGFloat, y: CGFloat)] = [(0, 0.15, 0.85), (1.6, 0.34, 0.42), (3.4, 0.62, 0.55), (5.2, 0.48, 0.30), (7, 0.80, 0.78)]
        for i in 0..<(stops.count - 1) where time <= stops[i + 1].t {
            let a = stops[i], b = stops[i + 1]
            let p = (time - a.t) / (b.t - a.t), eased = CGFloat(p * p * (3 - 2 * p))
            return CGPoint(x: (a.x + (b.x - a.x) * eased) * width, y: (a.y + (b.y - a.y) * eased) * height)
        }
        return CGPoint(x: stops[stops.count - 1].x * width, y: stops[stops.count - 1].y * height)
    }

    static func draw(_ c: CGContext, time: Double, width w: CGFloat, height h: CGFloat) {
        // Background: a slow colour drift, so any two moments look different (which lets tests tell frames apart).
        let drift = CGFloat(time / 7)
        let colors = [CGColor(red: 0.16 + 0.5 * drift, green: 0.30, blue: 0.85 - 0.45 * drift, alpha: 1),
                      CGColor(red: 0.85 - 0.3 * drift, green: 0.35 + 0.3 * drift, blue: 0.55, alpha: 1)] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 1]) {
            c.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: w, y: h), options: [])
        }
        // A window.
        let window = CGRect(x: w * 0.14, y: h * 0.14, width: w * 0.72, height: h * 0.70)
        let path = CGPath(roundedRect: window, cornerWidth: 14, cornerHeight: 14, transform: nil)
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: -14), blur: 36, color: CGColor(gray: 0, alpha: 0.4))
        c.addPath(path); c.setFillColor(CGColor(gray: 0.97, alpha: 1)); c.fillPath()
        c.restoreGState()
        c.saveGState()
        c.addPath(path); c.clip()
        c.setFillColor(CGColor(gray: 0.88, alpha: 1))
        c.fill(CGRect(x: window.minX, y: window.maxY - 34, width: window.width, height: 34))
        for (i, color) in [CGColor(red: 1, green: 0.37, blue: 0.34, alpha: 1), CGColor(red: 1, green: 0.74, blue: 0.18, alpha: 1), CGColor(red: 0.16, green: 0.79, blue: 0.25, alpha: 1)].enumerated() {
            c.setFillColor(color)
            c.fillEllipse(in: CGRect(x: window.minX + 14 + CGFloat(i) * 22, y: window.maxY - 24, width: 12, height: 12))
        }
        // Lines of "text", drawn in as the clip plays.
        for line in 0..<6 {
            let reveal = CGFloat(max(0, min(1, (time - 0.3 - Double(line) * 0.9) / 0.9)))
            let width = (window.width - 80) * reveal * (line % 3 == 2 ? 0.55 : 1)
            c.setFillColor(CGColor(gray: line == 0 ? 0.25 : 0.72, alpha: 1))
            c.addPath(CGPath(roundedRect: CGRect(x: window.minX + 40, y: window.maxY - 84 - CGFloat(line) * 38, width: max(0, width), height: line == 0 ? 16 : 10), cornerWidth: 5, cornerHeight: 5, transform: nil))
            c.fillPath()
        }
        c.restoreGState()
        // Click rings.
        for click in clicks {
            let age = time - click
            guard age >= 0, age < 0.6 else { continue }
            let at = pointer(at: click, width: w, height: h)
            let radius = 8 + CGFloat(age / 0.6) * 46
            c.setStrokeColor(CGColor(red: 1, green: 0.3, blue: 0.3, alpha: CGFloat(1 - age / 0.6)))
            c.setLineWidth(4)
            c.strokeEllipse(in: CGRect(x: at.x - radius, y: at.y - radius, width: radius * 2, height: radius * 2))
        }
        // The pointer.
        let p = pointer(at: time, width: w, height: h)
        c.saveGState()
        c.translateBy(x: p.x, y: p.y)
        c.beginPath()
        c.move(to: .zero); c.addLine(to: CGPoint(x: 0, y: -26)); c.addLine(to: CGPoint(x: 7, y: -20)); c.addLine(to: CGPoint(x: 12, y: -31))
        c.addLine(to: CGPoint(x: 17, y: -29)); c.addLine(to: CGPoint(x: 12, y: -18)); c.addLine(to: CGPoint(x: 20, y: -18)); c.closePath()
        c.setFillColor(CGColor(gray: 0, alpha: 1)); c.setStrokeColor(CGColor(gray: 1, alpha: 1)); c.setLineWidth(1.8)
        c.drawPath(using: .fillStroke)
        c.restoreGState()
    }
}
