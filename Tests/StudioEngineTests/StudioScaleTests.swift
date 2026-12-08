import AVFoundation
import CoreGraphics
import Foundation
import Testing
@testable import StudioEngine

struct StudioScaleTests {
    @Test func aChosenSizeSetsTheShorterSideKeepsTheShapeAndStaysEven() {
        #expect(StudioScale.original.apply(to: CGSize(width: 1921, height: 1081)) == CGSize(width: 1920, height: 1080))      // even, as video needs
        #expect(StudioScale.p720.apply(to: CGSize(width: 2560, height: 1440)) == CGSize(width: 1280, height: 720))
        #expect(StudioScale.p480.apply(to: CGSize(width: 960, height: 540)) == CGSize(width: 852, height: 480))
        #expect(StudioScale.p1440.apply(to: CGSize(width: 1920, height: 1080)) == CGSize(width: 2560, height: 1440))
        #expect(StudioScale.p2160.apply(to: CGSize(width: 1920, height: 1080)) == CGSize(width: 3840, height: 2160))
        #expect(StudioScale.p720.apply(to: CGSize(width: 1080, height: 1920)) == CGSize(width: 720, height: 1280))       // upright video
        #expect(StudioScale.p2160.apply(to: CGSize(width: 3440, height: 1440)).width == 4096)                            // very wide: held to what players take
        #expect(StudioScale.p1080.enlarges(CGSize(width: 960, height: 540)) && !StudioScale.p480.enlarges(CGSize(width: 960, height: 540)))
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

    @Test func a4KExportIsReally4K() async throws {
        let source = try await Fixture.shared.clip()
        let out = temporaryURL("mp4")
        defer { try? FileManager.default.removeItem(at: out) }
        try await StudioExporter.export(asset: AVURLAsset(url: source), sourceURL: source, timeline: EditTimeline(sourceDuration: 6), to: out, format: .mp4,
                                        quality: .smaller, scale: .p2160) { _ in }
        let track = try #require(try await AVURLAsset(url: out).loadTracks(withMediaType: .video).first)
        let natural = try await AVURLAsset(url: source).loadTracks(withMediaType: .video)[0].load(.naturalSize)
        #expect(try await track.load(.naturalSize) == StudioScale.p2160.apply(to: natural))
        #expect(try await track.load(.naturalSize).height == 2160)
    }

    @Test func theMeasuredSizeIsCloseToWhatIsReallySaved() async throws {
        let source = try await Fixture.shared.clip()
        let out = temporaryURL("mp4")
        defer { try? FileManager.default.removeItem(at: out) }
        var timeline = EditTimeline(sourceDuration: 6)
        timeline.setTrim(TimeSpan(1, 5))
        for scale in [StudioScale.original, .p1080] {
            let said = try await StudioExporter.sampledBytes(asset: AVURLAsset(url: source), timeline: timeline, quality: .original, scale: scale)
            try await StudioExporter.export(asset: AVURLAsset(url: source), sourceURL: source, timeline: timeline, to: out, format: .mp4, quality: .original, scale: scale) { _ in }
            let real = Int64((try FileManager.default.attributesOfItem(atPath: out.path)[.size] as? Int) ?? 0)
            #expect(real > 0 && Double(said) > Double(real) * 0.7 && Double(said) < Double(real) * 1.4, "said \(said), saved \(real)")
        }
    }
}
