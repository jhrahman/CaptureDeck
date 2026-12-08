import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import RecordingEngine

/// A long GIF is written in pieces and joined. The result must be one ordinary GIF: every frame, in order, with its time and colours.
struct GIFJoinTests {
    private func solid(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> CGImage {
        let context = CGContext(data: nil, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(srgbRed: red, green: green, blue: blue, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
        return context.makeImage()!
    }

    private func piece(_ colours: [(CGFloat, CGFloat, CGFloat)]) throws -> Data {
        let data = NSMutableData()
        let file = try #require(CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, colours.count, nil))
        CGImageDestinationSetProperties(file, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for colour in colours {
            CGImageDestinationAddImage(file, solid(colour.0, colour.1, colour.2), [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.2, kCGImagePropertyGIFUnclampedDelayTime: 0.2]] as CFDictionary)
        }
        #expect(CGImageDestinationFinalize(file))
        return data as Data
    }

    private func middle(_ image: CGImage) -> (Int, Int, Int) {
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: -32, y: -24, width: 64, height: 48))
        return (Int(pixel[0]), Int(pixel[1]), Int(pixel[2]))
    }

    @Test func joinedPiecesKeepEveryFrameItsTimeAndItsOwnColours() throws {
        let colours: [(CGFloat, CGFloat, CGFloat)] = [(1, 0, 0), (0, 1, 0), (0, 0, 1), (1, 1, 0), (0, 1, 1), (1, 0, 1)]
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("joined-\(UUID().uuidString).gif")
        defer { try? FileManager.default.removeItem(at: out) }
        var joiner = try GIFJoiner(to: out)
        // Three pieces with different colour tables.
        for start in stride(from: 0, to: colours.count, by: 2) { try joiner.append(try piece(Array(colours[start..<start + 2]))) }
        try joiner.finish()
        let source = try #require(CGImageSourceCreateWithURL(out as CFURL, nil))
        #expect(CGImageSourceGetCount(source) == 6)
        let whole = CGImageSourceCopyProperties(source, nil) as? [CFString: Any]
        #expect((whole?[kCGImagePropertyGIFDictionary] as? [CFString: Any])?[kCGImagePropertyGIFLoopCount] as? Int == 0, "repeats for ever")
        for (index, colour) in colours.enumerated() {
            let image = try #require(CGImageSourceCreateImageAtIndex(source, index, nil))
            let (r, g, b) = middle(image)
            #expect(abs(r - Int(colour.0 * 255)) < 30 && abs(g - Int(colour.1 * 255)) < 30 && abs(b - Int(colour.2 * 255)) < 30, "frame \(index) is \(r) \(g) \(b)")
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let delay = (properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any])?[kCGImagePropertyGIFUnclampedDelayTime] as? Double
            #expect(abs((delay ?? 0) - 0.2) < 0.001)
        }
    }

    @Test func aDamagedPieceIsRefusedNotWritten() throws {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("broken-\(UUID().uuidString).gif")
        defer { try? FileManager.default.removeItem(at: out) }
        var joiner = try GIFJoiner(to: out)
        #expect(throws: RecordingError.self) { try joiner.append(Data("GIF89a".utf8)) }
        let good = try piece([(1, 0, 0)])
        #expect(throws: RecordingError.self) { try joiner.append(good.prefix(good.count - 3)) }
    }
}
