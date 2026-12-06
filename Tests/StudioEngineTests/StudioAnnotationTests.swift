import AVFoundation
import CoreGraphics
import Foundation
import Testing
@testable import StudioEngine

struct StudioAnnotationTests {
    private func export(_ notes: [StudioAnnotation], zoom: ZoomTrack? = nil) async throws -> AVURLAsset {
        let source = try await Fixture.shared.clip()
        let out = temporaryURL("mp4")
        var timeline = EditTimeline(sourceDuration: 6)
        timeline.cut(TimeSpan(5.9, 6))
        try await StudioExporter.export(asset: AVURLAsset(url: source), sourceURL: source, timeline: timeline, to: out, format: .mp4, quality: .original,
                                        zoom: zoom, annotations: notes) { _ in }
        return AVURLAsset(url: out)
    }

    @Test func aLabelFadesInStaysAndFadesOutAndOnlyWithinItsSpan() {
        let item = StudioAnnotation(kind: .text, span: TimeSpan(2, 5))
        #expect(item.opacity(at: 1.9) == 0 && item.opacity(at: 5.1) == 0)
        #expect(item.opacity(at: 2) == 0 && item.opacity(at: 3.5) == 1 && item.opacity(at: 5) == 0)
        #expect(item.opacity(at: 2.125) > 0.4 && item.opacity(at: 2.125) < 0.6)
        #expect(StudioAnnotation(kind: .box, span: TimeSpan(0, 1), x: 4, y: -3, size: 9).x == 1 && StudioAnnotation(kind: .box, span: TimeSpan(0, 1), size: 9).size == 0.9)
    }

    @Test func aLabelAndABoxAreDrawnWhereTheyWerePlacedDuringTheirSpanOnly() async throws {
        let none = try await export([], zoom: ZoomTrack(segments: [ZoomSegment(span: TimeSpan(5.2, 5.8), x: 0.5, y: 0.5)]))
        let notes = [StudioAnnotation(kind: .text, span: TimeSpan(1, 4), x: 0.5, y: 0.8, text: "Click here", size: 0.06),
                     StudioAnnotation(kind: .box, span: TimeSpan(1, 4), x: 0.8, y: 0.3, size: 0.2)]
        let drawn = try await export(notes, zoom: ZoomTrack(segments: [ZoomSegment(span: TimeSpan(5.2, 5.8), x: 0.5, y: 0.5)]))
        defer { for a in [none, drawn] { try? FileManager.default.removeItem(at: a.url) } }
        let text = CGRect(x: 0.4, y: 0.76, width: 0.2, height: 0.08), box = CGRect(x: 0.7, y: 0.2, width: 0.2, height: 0.2)
        #expect(try await rectDifference(none, drawn, at: 2.5, rect: text) > 6)
        #expect(try await rectDifference(none, drawn, at: 2.5, rect: box) > 1)
        #expect(try await rectDifference(none, drawn, at: 0.5, rect: text) < 1)              // before
        #expect(try await rectDifference(none, drawn, at: 4.5, rect: text) < 1)              // after
        #expect(try await rectDifference(none, drawn, at: 2.5, rect: CGRect(x: 0.05, y: 0.05, width: 0.15, height: 0.15)) < 1)
    }

    @Test func anEmptyLabelDrawsNothingAndAnnotationsSurviveTheProjectFile() throws {
        let scene = StudioAnnotationScene([StudioAnnotation(kind: .text, span: TimeSpan(0, 2), text: "   ")], video: CGSize(width: 960, height: 540))
        #expect(scene.isEmpty)
        let list = [StudioAnnotation(kind: .text, span: TimeSpan(1, 3), x: 0.2, y: 0.7, text: "Hi", size: 0.07)]
        #expect(try JSONDecoder().decode([StudioAnnotation].self, from: try JSONEncoder().encode(list)) == list)
        #expect(StudioFraming.changesFrames(framing: nil, pointer: nil, annotations: list) && !StudioFraming.changesFrames(framing: nil, pointer: nil))
    }
}

struct StudioDrawingTests {
    @Test func aLineDrawnWhileRecordingShowsWhereItWasDrawnDuringItsTimeOnly() async throws {
        let source = try await Fixture.shared.clip()
        func export(_ notes: [StudioAnnotation]) async throws -> AVURLAsset {
            let out = temporaryURL("mp4")
            var timeline = EditTimeline(sourceDuration: 6); timeline.cut(TimeSpan(5.9, 6))
            try await StudioExporter.export(asset: AVURLAsset(url: source), sourceURL: source, timeline: timeline, to: out, format: .mp4, quality: .original, annotations: notes) { _ in }
            return AVURLAsset(url: out)
        }
        let none = try await export([])
        let drawn = try await export([StudioAnnotation(kind: .stroke, span: TimeSpan(1, 4), text: "", size: 0.012, path: [0.6, 0.6, 0.8, 0.6, 0.9, 0.85])])
        defer { for a in [none, drawn] { try? FileManager.default.removeItem(at: a.url) } }
        let region = CGRect(x: 0.58, y: 0.55, width: 0.34, height: 0.35)
        #expect(try await rectDifference(none, drawn, at: 2.5, rect: region) > 3)
        let before = try await rectDifference(none, drawn, at: 0.4, rect: region), after = try await rectDifference(none, drawn, at: 5, rect: region)
        #expect(before < 1 && after < 1)
        #expect(try await rectDifference(none, drawn, at: 2.5, rect: CGRect(x: 0.02, y: 0.02, width: 0.2, height: 0.2)) < 1)
    }

    @Test func aDrawingNeedsAPathAndOldFilesWithoutOneStillLoad() throws {
        let scene = StudioAnnotationScene([StudioAnnotation(kind: .stroke, span: TimeSpan(0, 2), text: "", path: [0.1, 0.1])], video: CGSize(width: 960, height: 540))
        #expect(scene.isEmpty)
        let old = #"{"id":"6E3D0B0D-0000-4000-8000-000000000001","kind":"text","span":{"start":1,"end":2},"x":0.5,"y":0.5,"text":"Hi","size":0.05}"#
        let item = try JSONDecoder().decode(StudioAnnotation.self, from: Data(old.utf8))
        #expect(item.path == nil && item.text == "Hi")
        let drawing = StudioAnnotation(kind: .stroke, span: TimeSpan(1, 3), text: "", path: [0.1, 0.2, 0.3, 0.4])
        #expect(try JSONDecoder().decode(StudioAnnotation.self, from: try JSONEncoder().encode(drawing)) == drawing)
    }
}
