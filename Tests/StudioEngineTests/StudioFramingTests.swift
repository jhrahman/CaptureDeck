import AVFoundation
import CoreGraphics
import CoreModels
import EditorEngine
import Foundation
import RecordingEngine
import Testing
@testable import StudioEngine

/// RGB of the pixel at (x, y) measured from the top left of the frame at `seconds`.
private func pixel(_ asset: AVAsset, at seconds: Double, x: Int, y: Int) async throws -> (r: Int, g: Int, b: Int, size: CGSize) {
    let generator = AVAssetImageGenerator(asset: asset)
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    let image = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
    var bytes = [UInt8](repeating: 0, count: 4)
    let context = CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
    return (Int(bytes[0]), Int(bytes[1]), Int(bytes[2]), CGSize(width: image.width, height: image.height))
}

struct StudioFramingTests {
    private let red = RGBAColor(red: 1, green: 0, blue: 0)
    private var style: BeautifyStyle { BeautifyStyle(background: .solid(red), padding: 40, cornerRadius: 20, shadow: .off, frame: .none) }

    @Test func theStageIsEvenAndHoldsTheVideoWithTheBackgroundAroundIt() throws {
        let stage = try #require(BeautifyRenderer.stage(forVideo: CGSize(width: 640, height: 360), style: style))
        #expect(Int(stage.size.width) % 2 == 0 && Int(stage.size.height) % 2 == 0)
        #expect(stage.size.width > 640 && stage.size.height > 360)
        #expect(stage.video.size == CGSize(width: 640, height: 360))
        #expect(stage.mask.width == Int(stage.size.width) && stage.backdrop.height == Int(stage.size.height))
    }

    @Test func aPlainStyleChangesNothing() async throws {
        let asset = AVURLAsset(url: try await Fixture.shared.clip())
        #expect(try await StudioFraming.videoComposition(for: asset, style: nil) == nil)
        #expect(try await StudioFraming.videoComposition(for: asset, style: BeautifyStyle()) == nil)
    }

    @Test func aFramedExportIsBiggerHasTheBackgroundAndKeepsTheVideoAndItsLength() async throws {
        let source = try await Fixture.shared.clip()
        let asset = AVURLAsset(url: source)
        let out = temporaryURL("mp4")
        defer { try? FileManager.default.removeItem(at: out) }
        var timeline = EditTimeline(sourceDuration: 6)
        timeline.cut(TimeSpan(2, 3))
        try await StudioExporter.export(asset: asset, sourceURL: source, timeline: timeline, to: out, format: .mp4, quality: .original, framing: style) { _ in }

        let result = AVURLAsset(url: out)
        let length = try await result.load(.duration).seconds
        #expect(abs(length - 5) < 0.2)
        let expected = StudioFraming.outputSize(forVideo: DemoClip.size, style: style)
        let corner = try await pixel(result, at: 1, x: 3, y: 3)
        #expect(corner.size == expected)
        #expect(corner.r > 200 && corner.g < 60 && corner.b < 60, "the corner shows the background, got \(corner)")
        let middle = try await pixel(result, at: 1, x: Int(expected.width / 2), y: Int(expected.height / 2))
        #expect(!(middle.r > 200 && middle.g < 60 && middle.b < 60), "the middle shows the video, not the background")
        // The video is the same picture as without the background: compare the centre of both.
        let plain = try await pixel(asset, at: 1, x: Int(DemoClip.size.width / 2), y: Int(DemoClip.size.height / 2))
        #expect(abs(plain.r - middle.r) < 40 && abs(plain.g - middle.g) < 40 && abs(plain.b - middle.b) < 40)
    }

    @Test func theEstimateGrowsWithTheBackgroundAndAnUneditedFramedVideoIsNotCopied() {
        let timeline = EditTimeline(sourceDuration: 6)
        let plain = StudioExporter.estimatedBytes(sourceBytes: 1_000_000, timeline: timeline, format: .mp4, quality: .original, width: 1280, height: 720, frameRate: 30)
        let framed = StudioExporter.estimatedBytes(sourceBytes: 1_000_000, timeline: timeline, format: .mp4, quality: .original, width: 1280, height: 720, frameRate: 30, framing: style)
        #expect(plain == 1_000_000)
        #expect((framed ?? 0) > 0 && framed != plain)
    }

    @Test func aFramedGIFHasTheBackground() async throws {
        let source = try await Fixture.shared.clip()
        let out = temporaryURL("gif")
        defer { try? FileManager.default.removeItem(at: out) }
        var timeline = EditTimeline(sourceDuration: 6)
        timeline.cut(TimeSpan(2, 6))
        try await StudioExporter.export(asset: AVURLAsset(url: source), sourceURL: source, timeline: timeline, to: out, format: .gif, quality: .original, framing: style) { _ in }
        let image = try #require(CGImageSourceCreateWithURL(out as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        #expect(image.width > 0 && image.height > 0)
        let ratio = Double(image.width) / Double(image.height)
        let expected = StudioFraming.outputSize(forVideo: DemoClip.size, style: style)
        #expect(abs(ratio - expected.width / expected.height) < 0.02)
    }
}

struct StudioFramingSpeedTests {
    /// A frame is a move and a blend on the GPU, so a framed export must stay close to an unframed one and far faster than real time.
    @Test func aFramedExportIsNotMuchSlowerThanAnUnframedOneAndFasterThanRealTime() async throws {
        let source = try await Fixture.shared.clip()
        let asset = AVURLAsset(url: source)
        var timeline = EditTimeline(sourceDuration: 6)
        timeline.cut(TimeSpan(5.9, 6))                         // an edit, so both really re-encode
        func seconds(_ style: BeautifyStyle?, pointer: PointerSetup? = nil, zoom: ZoomTrack? = nil) async throws -> Double {
            let out = temporaryURL("mp4")
            defer { try? FileManager.default.removeItem(at: out) }
            let start = Date()
            try await StudioExporter.export(asset: asset, sourceURL: source, timeline: timeline, to: out, format: .mp4, quality: .original, framing: style, pointer: pointer, zoom: zoom) { _ in }
            return Date().timeIntervalSince(start)
        }
        _ = try await seconds(nil)                              // warm up
        let plain = try await seconds(nil)
        let framed = try await seconds(BeautifyStyle.looks[2].style)
        let track = PointerTrack(duration: 6, samples: [.init(time: 0, x: 0.2, y: 0.2), .init(time: 5, x: 0.8, y: 0.8)], clicks: [.init(time: 1, x: 0.3, y: 0.3), .init(time: 3, x: 0.6, y: 0.6)])
        let everything = try await seconds(BeautifyStyle.looks[2].style, pointer: PointerSetup(track: track, style: PointerStyle()),
                                           zoom: ZoomTrack.fromClicks(track, sourceDuration: 6))
        #expect(everything < 5.9 / 2, "background, pointer and zoom together took \(everything) s for 5.9 s of video")
        #expect(everything < plain * 3 + 0.5, "everything \(everything) s against plain \(plain) s")
        #expect(framed < 5.9 / 2, "framed export took \(framed) s for 5.9 s of video")
        #expect(framed < plain * 3 + 0.5, "framed \(framed) s against plain \(plain) s")
    }
}
