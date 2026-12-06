import Foundation
import Testing
@testable import RecordingEngine

struct PointerTrackTests {
    private let track = PointerTrack(duration: 4, samples: [.init(time: 1, x: 0.2, y: 0.4), .init(time: 2, x: 0.6, y: 0.8), .init(time: 3, x: 0.6, y: 0.8)],
                                     clicks: [.init(time: 2, x: 0.6, y: 0.8)])

    @Test func theTrackIsFoundBetweenSamplesAndHeldAtTheEnds() throws {
        let mid = try #require(track.position(at: 1.5))
        #expect(abs(mid.x - 0.4) < 1e-9 && abs(mid.y - 0.6) < 1e-9)
        #expect(track.position(at: 0)?.x == 0.2 && track.position(at: 9)?.y == 0.8)
        #expect(PointerTrack().position(at: 1) == nil)
    }

    @Test func clicksAreFoundInTheMomentsAfterThem() {
        #expect(track.clicks(before: 2.2, within: 0.5).count == 1)
        #expect(track.clicks(before: 2.6, within: 0.5).isEmpty && track.clicks(before: 1.9, within: 0.5).isEmpty)
    }

    @Test func aTrackSurvivesAFileAndIsSmall() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pt-\(UUID().uuidString).pointer.json")
        defer { try? FileManager.default.removeItem(at: url) }
        try track.write(to: url)
        #expect(PointerTrack.read(from: url) == track)
        #expect(PointerTrack.file(for: URL(fileURLWithPath: "/a/b/Rec.mov")).lastPathComponent == "Rec.pointer.json")
        #expect(PointerTrack.read(from: URL(fileURLWithPath: "/nonexistent.json")) == nil)
        let big = PointerTrack(duration: 600, samples: (0..<36_000).map { .init(time: Double($0) / 60, x: Double($0 % 100) / 100, y: 0.5) })
        #expect(try JSONEncoder().encode(big).count < 1_500_000)
    }

    @Test func theRecorderKeepsPositionsInThePictureSkipsRepeatsAndStopsDuringAPause() {
        let clock = Clock()
        let recorder = PointerRecorder(area: { CGRect(x: 100, y: 200, width: 400, height: 200) }, clock: { clock.now })
        recorder.ingest(x: 300, y: 300, clicked: false)                    // the middle
        clock.now = 1
        recorder.ingest(x: 300, y: 300, clicked: false)                    // no movement: not kept
        recorder.ingest(x: 500, y: 400, clicked: true)                     // the bottom right corner, clicked
        recorder.pause(); clock.now = 5; recorder.resume()
        recorder.ingest(x: 100, y: 200, clicked: false)
        let track = recorder.stop(duration: 3)
        #expect(track.samples.map(\.x) == [0.5, 1.0, 0.0] && track.samples.map(\.y) == [0.5, 1.0, 0.0])
        #expect(track.clicks.count == 1 && track.clicks[0].time == 1)
        #expect(track.samples[2].time == 1)                                  // the paused time is not counted
    }
}

private final class Clock: @unchecked Sendable { var now = 0.0 }

struct RecordingMarksTests {
    @Test func marksAreKeptWithTheirMomentAndPlaceAndSkippedWhilePaused() {
        let clock = MarkClock()
        let recorder = PointerRecorder(area: { CGRect(x: 0, y: 0, width: 400, height: 200) }, clock: { clock.now })
        clock.now = 1; recorder.markAt(x: 100, y: 50, kind: .marker)
        clock.now = 2; recorder.markAt(x: 900, y: -20, kind: .zoom)                     // off the picture: held at the edge
        recorder.pause(); clock.now = 5; recorder.markAt(x: 10, y: 10, kind: .marker); recorder.resume()
        let track = recorder.stop(duration: 6)
        #expect(track.marks.count == 2 && track.marks[0] == .init(time: 1, x: 0.25, y: 0.25, kind: .marker))
        #expect(track.marks[1].kind == .zoom && track.marks[1].x == 1 && track.marks[1].y == 0)
    }

    @Test func filesFromBeforeMarksExistedStillLoadAndMarksSurviveAFile() throws {
        let old = #"{"duration":3,"samples":[[0,0.5,0.5]],"clicks":[]}"#
        #expect(try JSONDecoder().decode(PointerTrack.self, from: Data(old.utf8)).marks.isEmpty)
        let track = PointerTrack(duration: 3, samples: [], clicks: [], marks: [.init(time: 1, x: 0.5, y: 0.5, kind: .zoom)])
        #expect(try JSONDecoder().decode(PointerTrack.self, from: try JSONEncoder().encode(track)) == track)
    }
}

private final class MarkClock: @unchecked Sendable { var now = 0.0 }

struct RecordingStrokesTests {
    @Test func aLineDrawnOnTheScreenIsKeptInPictureFractionsWithItsTimesAndNotWhilePaused() throws {
        let clock = StrokeClock()
        let recorder = PointerRecorder(area: { CGRect(x: 100, y: 100, width: 400, height: 200) }, clock: { clock.now })
        clock.now = 2
        let start = recorder.recordedTime()
        #expect(start == 2)
        recorder.addStroke(globalPoints: [CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 200), CGPoint(x: 900, y: 900)], start: 2, end: 3)
        recorder.addStroke(globalPoints: [CGPoint(x: 1, y: 1)], start: 3, end: 4)                         // one point is not a line
        recorder.pause(); #expect(recorder.recordedTime() == nil); clock.now = 9; recorder.resume()
        #expect(recorder.recordedTime() == 2)                                                              // 7 s paused are left out
        let track = recorder.stop(duration: 5)
        #expect(track.strokes.count == 1 && track.strokes[0].start == 2 && track.strokes[0].end == 3)
        #expect(Array(track.strokes[0].points.prefix(4)) == [0, 0, 0.5, 0.5] && track.strokes[0].points.suffix(2).allSatisfy { $0 == 1.05 })
        let old = #"{"duration":3,"samples":[],"clicks":[]}"#
        #expect(try JSONDecoder().decode(PointerTrack.self, from: Data(old.utf8)).strokes.isEmpty)
    }
}

private final class StrokeClock: @unchecked Sendable { var now = 0.0 }
