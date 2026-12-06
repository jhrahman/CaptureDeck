import Foundation
import RecordingEngine
import Testing
@testable import StudioEngine

struct StudioZoomTests {
    @Test func theViewEasesInHoldsAndEasesOutAroundThePoint() {
        let track = ZoomTrack(segments: [ZoomSegment(span: TimeSpan(2, 6), x: 0.5, y: 0.5, scale: 2)])
        #expect(track.view(at: 1) == .whole && track.view(at: 7) == .whole)
        #expect(track.view(at: 2).scale == 1 && abs(track.view(at: 4).scale - 2) < 1e-9 && track.view(at: 6).scale == 1)
        let early = track.view(at: 2.2).scale, later = track.view(at: 2.3).scale
        #expect(early > 1 && early < later && later < 2)
        let held = track.view(at: 4)
        #expect(abs(held.originX - 0.25) < 1e-9 && abs(held.originY - 0.25) < 1e-9)
        let mapped = held.map(x: 0.5, y: 0.5)
        #expect(abs(mapped.x - 0.5) < 1e-9 && abs(mapped.y - 0.5) < 1e-9)           // the point stays put
    }

    @Test func aZoomNearAnEdgeNeverShowsWhatIsPastTheEdge() {
        let track = ZoomTrack(segments: [ZoomSegment(span: TimeSpan(0, 4), x: 0.98, y: 0.02, scale: 2)])
        let v = track.view(at: 2)
        #expect(abs(v.originX - 0.5) < 1e-9 && v.originY == 0)
    }

    @Test func segmentsAreKeptInOrderWithoutOverlapAndTooShortOnesAreDropped() {
        var track = ZoomTrack(segments: [ZoomSegment(span: TimeSpan(5, 8), x: 0.1, y: 0.1), ZoomSegment(span: TimeSpan(1, 3), x: 0.9, y: 0.9),
                                         ZoomSegment(span: TimeSpan(3, 3.2), x: 0.5, y: 0.5)])
        #expect(track.segments.map(\.span.start) == [1, 5])
        track.add(ZoomSegment(span: TimeSpan(2.5, 6), x: 0.5, y: 0.5))             // replaces what it overlaps
        #expect(track.segments.count == 1 && track.segments[0].span == TimeSpan(2.5, 6))
        let id = track.segments[0].id
        track.setScale(9, for: id)
        #expect(track.segments[0].scale == 4)
        track.remove(id)
        #expect(track.isEmpty)
    }

    @Test func clicksMakeZoomsAndNearbyClicksShareOne() {
        let clicks: [PointerTrack.Click] = [.init(time: 2, x: 0.3, y: 0.3), .init(time: 3, x: 0.32, y: 0.31), .init(time: 8, x: 0.8, y: 0.7), .init(time: 10.5, x: 0.1, y: 0.1)]
        let zooms = ZoomTrack.fromClicks(PointerTrack(duration: 12, samples: [], clicks: clicks), scale: 2.5, sourceDuration: 12)
        #expect(zooms.segments.count == 3)
        #expect(zooms.segments[0].span == TimeSpan(1.5, 4.8) && zooms.segments[0].x == 0.3 && zooms.segments[0].scale == 2.5)
        #expect(zooms.segments[1].span.start == 7.5 && zooms.segments[1].x == 0.8)
        #expect(zooms.segments[2].x == 0.1 && zooms.segments[2].span.start >= zooms.segments[1].span.end)
        #expect(ZoomTrack.fromClicks(PointerTrack(), sourceDuration: 10).isEmpty)
        let end = ZoomTrack.fromClicks(PointerTrack(duration: 5, samples: [], clicks: [.init(time: 4.9, x: 0.5, y: 0.5)]), sourceDuration: 5)
        #expect(end.segments.first.map { $0.span.end <= 5 } ?? true)
    }

    @Test func aTrackSurvivesTheProjectFile() throws {
        let track = ZoomTrack(segments: [ZoomSegment(span: TimeSpan(1, 3), x: 0.2, y: 0.4, scale: 3)])
        #expect(try JSONDecoder().decode(ZoomTrack.self, from: try JSONEncoder().encode(track)) == track)
    }
}

struct LiveZoomTests {
    @Test func zoomHereKeyPressesBecomeZoomsAroundThePointerAndMarkersDoNot() {
        let track = PointerTrack(duration: 20, marks: [.init(time: 5, x: 0.3, y: 0.7, kind: .zoom), .init(time: 8, x: 0.5, y: 0.5, kind: .marker),
                                                        .init(time: 19, x: 0.9, y: 0.1, kind: .zoom)])
        let zooms = ZoomTrack.fromMarks(track, scale: 3, sourceDuration: 20)
        #expect(zooms.segments.count == 2)
        #expect(zooms.segments[0].span == TimeSpan(4.7, 8) && zooms.segments[0].x == 0.3 && zooms.segments[0].y == 0.7 && zooms.segments[0].scale == 3)
        #expect(zooms.segments[1].span.end == 20)
        #expect(ZoomTrack.fromMarks(PointerTrack(), sourceDuration: 10).isEmpty)
    }
}
