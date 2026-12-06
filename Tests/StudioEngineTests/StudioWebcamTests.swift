import AVFoundation
import CoreGraphics
import Foundation
import Testing
@testable import StudioEngine

struct StudioWebcamTests {
    private func export(_ webcam: WebcamSetup?, timeline: EditTimeline? = nil) async throws -> AVURLAsset {
        let source = try await Fixture.shared.clip()
        let out = temporaryURL("mp4")
        try await StudioExporter.export(asset: AVURLAsset(url: source), sourceURL: source, timeline: timeline ?? EditTimeline(sourceDuration: 6), to: out,
                                        format: .mp4, quality: .original, webcam: webcam) { _ in }
        return AVURLAsset(url: out)
    }

    /// The bubble sits at the bottom right by default: a box around where it should be, and one well away from it.
    private let bubble = CGRect(x: 0.74, y: 0.62, width: 0.2, height: 0.33)
    private let elsewhere = CGRect(x: 0.05, y: 0.05, width: 0.2, height: 0.2)

    @Test func theCameraShowsAsABubbleInTheCornerAndNowhereElse() async throws {
        let camera = try await Fixture.shared.clip()
        let plain = try await export(WebcamSetup(url: camera, style: WebcamStyle(visible: false)), timeline: { var t = EditTimeline(sourceDuration: 6); t.cut(TimeSpan(5.9, 6)); return t }())
        let with = try await export(WebcamSetup(url: camera), timeline: { var t = EditTimeline(sourceDuration: 6); t.cut(TimeSpan(5.9, 6)); return t }())
        defer { for a in [plain, with] { try? FileManager.default.removeItem(at: a.url) } }
        let tracks = try await with.loadTracks(withMediaType: .video)
        let length = try await with.load(.duration).seconds
        #expect(tracks.count == 1 && abs(length - 5.9) < 0.2)
        #expect(try await rectDifference(plain, with, at: 2, rect: bubble) > 3)
        #expect(try await rectDifference(plain, with, at: 2, rect: elsewhere) < 1)
    }

    @Test func aHiddenCameraChangesNothingAndTheCameraTrackFollowsEditsAndItsOffset() async throws {
        #expect(!StudioFraming.changesFrames(framing: nil, pointer: nil, webcam: WebcamSetup(url: URL(fileURLWithPath: "/x"), style: WebcamStyle(visible: false))))
        #expect(StudioFraming.changesFrames(framing: nil, pointer: nil, webcam: WebcamSetup(url: URL(fileURLWithPath: "/x"))))

        let source = AVURLAsset(url: try await Fixture.shared.clip())
        var timeline = EditTimeline(sourceDuration: 6)
        timeline.cut(TimeSpan(1, 2))
        timeline.setSpeed(2, over: TimeSpan(3, 5))
        let camera = try await Fixture.shared.clip()
        let composition = try await StudioComposition.build(asset: source, timeline: timeline, webcam: WebcamSetup(url: camera, offset: 0.5))
        let tracks = try await composition.loadTracks(withMediaType: .video)
        #expect(tracks.count == 2)
        let edited = try await composition.load(.duration).seconds
        #expect(abs(edited - 4) < 0.1)                                          // 6 - 1 cut - 1 saved by 2x
        let cam = try #require(tracks.last)
        let range = try await cam.load(.timeRange)
        #expect(range.start.seconds < 0.05 && range.duration.seconds > 3.5 && range.duration.seconds <= edited + 0.01)
    }

    @Test func theBubbleSizeAndCornerAreKeptInTheProjectFileAndClamped() throws {
        let style = WebcamStyle(corner: .topLeft, size: 5, shape: .rounded, mirrored: false)
        #expect(style.size == 0.45)
        #expect(try JSONDecoder().decode(WebcamStyle.self, from: try JSONEncoder().encode(style)) == style)
        let info = WebcamInfo(offset: 0.25)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("cam-\(UUID().uuidString).mov")
        try info.write(forCamera: url)
        defer { try? FileManager.default.removeItem(at: WebcamInfo.file(forCamera: url)) }
        #expect(WebcamInfo.read(forCamera: url) == info && WebcamInfo.read(forCamera: URL(fileURLWithPath: "/none.mov")) == nil)
    }
}
