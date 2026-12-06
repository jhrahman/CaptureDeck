import AVFoundation
import CoreGraphics
import Foundation
import Testing
@testable import StudioEngine

struct StudioScaleTests {
    @Test func scalingOnlyShrinksAndKeepsTheShapeAndEvenSizes() {
        #expect(StudioScale.original.apply(to: CGSize(width: 1921, height: 1081)) == CGSize(width: 1920, height: 1080))      // even, as video needs
        #expect(StudioScale.p720.apply(to: CGSize(width: 2560, height: 1440)) == CGSize(width: 1280, height: 720))
        #expect(StudioScale.p480.apply(to: CGSize(width: 960, height: 540)) == CGSize(width: 852, height: 480))
        #expect(StudioScale.p1080.apply(to: CGSize(width: 960, height: 540)) == CGSize(width: 960, height: 540))          // never enlarged
        #expect(StudioScale.p720.apply(to: CGSize(width: 1000, height: 3000)).height == 720)
    }

    @Test func aScaledExportHasTheSmallerSizeTheSameLengthAndANarrowerEstimate() async throws {
        let source = try await Fixture.shared.clip()
        let out = temporaryURL("mp4")
        defer { try? FileManager.default.removeItem(at: out) }
        try await StudioExporter.export(asset: AVURLAsset(url: source), sourceURL: source, timeline: EditTimeline(sourceDuration: 6), to: out, format: .mp4,
                                        quality: .original, scale: .p480) { _ in }                       // unedited, yet it must be redrawn at the new size
        let asset = AVURLAsset(url: out)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        #expect(try await track.load(.naturalSize) == CGSize(width: 852, height: 480))
        #expect(abs(try await asset.load(.duration).seconds - 6) < 0.3)
        let full = StudioExporter.estimatedBytes(sourceBytes: 1_000_000, timeline: EditTimeline(sourceDuration: 6), format: .mp4, quality: .original, width: 960, height: 540, frameRate: 30)
        let small = StudioExporter.estimatedBytes(sourceBytes: 1_000_000, timeline: EditTimeline(sourceDuration: 6), format: .mp4, quality: .original, width: 960, height: 540, frameRate: 30, scale: .p480)
        #expect(full == 1_000_000 && (small ?? 0) > 0 && small != full)
    }
}
