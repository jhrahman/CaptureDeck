import AVFoundation
import CoreImage
import CoreGraphics
import EditorEngine
import Foundation
import RecordingEngine
import Testing
@testable import StudioEngine

/// The first frame at or after `seconds`, decoded the way a player would (AVAssetImageGenerator picks the wrong frame from these files).
private func frame(_ asset: AVAsset, at seconds: Double) async throws -> CGImage {
    let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
    let reader = try AVAssetReader(asset: asset)
    reader.timeRange = CMTimeRange(start: CMTime(seconds: max(0, seconds - 0.001), preferredTimescale: 600), duration: CMTime(seconds: 1, preferredTimescale: 600))
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    reader.add(output)
    #expect(reader.startReading())
    while let sample = output.copyNextSampleBuffer() {
        guard CMSampleBufferGetPresentationTimeStamp(sample).seconds >= seconds - 0.001, let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
        reader.cancelReading()
        return try #require(CIContext().createCGImage(CIImage(cvPixelBuffer: buffer), from: CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))))
    }
    throw StudioError.failed("no frame at \(seconds)")
}

/// How different a rectangle (fractions of the frame, from the top left) looks between the frames of two videos at `seconds`.
private func rectDifference(_ a: AVAsset, _ b: AVAsset, at seconds: Double, rect: CGRect) async throws -> Double {
    func crop(_ asset: AVAsset) async throws -> [UInt8] {
        let image = try await frame(asset, at: seconds)
        let box = CGRect(x: rect.minX * CGFloat(image.width), y: rect.minY * CGFloat(image.height), width: rect.width * CGFloat(image.width), height: rect.height * CGFloat(image.height))
        let piece = try #require(image.cropping(to: box))
        var bytes = [UInt8](repeating: 0, count: 24 * 24 * 4)
        let context = CGContext(data: &bytes, width: 24, height: 24, bitsPerComponent: 8, bytesPerRow: 96, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(piece, in: CGRect(x: 0, y: 0, width: 24, height: 24))
        return bytes
    }
    return difference(try await crop(a), try await crop(b))
}

struct StudioPointerTests {
    private let track = PointerTrack(duration: 6, samples: [.init(time: 0, x: 0.25, y: 0.25), .init(time: 6, x: 0.25, y: 0.25)],
                                     clicks: [.init(time: 2, x: 0.25, y: 0.25)])
    private let near = CGRect(x: 0.23, y: 0.23, width: 0.09, height: 0.12)       // where the pointer is drawn
    private let far = CGRect(x: 0.7, y: 0.6, width: 0.1, height: 0.1)

    private func export(_ pointer: PointerSetup?, framing: BeautifyStyle? = nil, timeline: EditTimeline? = nil) async throws -> AVURLAsset {
        let source = try await Fixture.shared.clip()
        let out = temporaryURL("mp4")
        try await StudioExporter.export(asset: AVURLAsset(url: source), sourceURL: source, timeline: timeline ?? EditTimeline(sourceDuration: 6), to: out,
                                        format: .mp4, quality: .original, framing: framing, pointer: pointer) { _ in }
        return AVURLAsset(url: out)
    }

    @Test func thePointerIsDrawnWhereItWasAndNowhereElse() async throws {
        let plain = try await export(nil, timeline: { var t = EditTimeline(sourceDuration: 6); t.cut(TimeSpan(5.9, 6)); return t }())
        let drawn = try await export(PointerSetup(track: track, style: PointerStyle()))
        defer { for a in [plain, drawn] { try? FileManager.default.removeItem(at: a.url) } }
        #expect(try await rectDifference(plain, drawn, at: 1, rect: near) > 4)
        #expect(try await rectDifference(plain, drawn, at: 1, rect: far) < 2)
    }

    @Test func aHiddenPointerDrawsNothingAndLeavesAnUneditedVideoToBeCopied() async throws {
        let setup = PointerSetup(track: track, style: PointerStyle(visible: false))
        #expect(!StudioFraming.changesFrames(framing: nil, pointer: setup))
        #expect(StudioFraming.changesFrames(framing: nil, pointer: PointerSetup(track: track, style: PointerStyle())))
        #expect(!StudioFraming.changesFrames(framing: nil, pointer: PointerSetup(track: PointerTrack(), style: PointerStyle())))
    }

    @Test func aClickShowsARippleForAMomentAndTheEstimateKnowsTheFileIsRedrawn() async throws {
        let withClick = try await export(PointerSetup(track: track, style: PointerStyle(clickEffect: true)))
        let without = try await export(PointerSetup(track: track, style: PointerStyle(clickEffect: false)))
        defer { for a in [withClick, without] { try? FileManager.default.removeItem(at: a.url) } }
        let ripple = CGRect(x: 0.2, y: 0.19, width: 0.1, height: 0.12)
        #expect(try await rectDifference(withClick, without, at: 2.2, rect: ripple) > 1)
        #expect(try await rectDifference(withClick, without, at: 4, rect: ripple) < 1)
        let estimate = StudioExporter.estimatedBytes(sourceBytes: 1_000_000, timeline: EditTimeline(sourceDuration: 6), format: .mp4, quality: .original,
                                                     width: 960, height: 540, frameRate: 30, pointer: PointerSetup(track: track, style: PointerStyle()))
        #expect(estimate != 1_000_000)
    }

    @Test func thePointerFollowsTheEditsAndTheBackground() async throws {
        var timeline = EditTimeline(sourceDuration: 6)
        timeline.cut(TimeSpan(0, 1))                                  // the video now starts one second in; the pointer must too
        let style = BeautifyStyle.looks[1].style
        let both = try await export(PointerSetup(track: track, style: PointerStyle()), framing: style, timeline: timeline)
        let frameOnly = try await export(nil, framing: style, timeline: timeline)
        defer { for a in [both, frameOnly] { try? FileManager.default.removeItem(at: a.url) } }
        let stage = try #require(BeautifyRenderer.stage(forVideo: DemoClip.size, style: style))
        let at = CGRect(x: (stage.video.minX + 0.25 * stage.video.width - 10) / stage.size.width, y: (stage.video.minY + 0.25 * stage.video.height - 10) / stage.size.height,
                        width: 0.06, height: 0.08)
        #expect(try await rectDifference(both, frameOnly, at: 1, rect: at) > 3)
    }
}
