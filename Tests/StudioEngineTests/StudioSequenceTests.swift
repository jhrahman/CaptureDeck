import Foundation
import Testing
@testable import StudioEngine

struct StudioSequenceTests {
    private func clips(_ lengths: [Double]) -> StudioSequence {
        StudioSequence(clips: lengths.enumerated().map { SequenceClip(path: "/tmp/\($0.offset).mp4", duration: $0.element) })
    }

    @Test func clipsAreLaidEndToEnd() {
        let s = clips([4, 3, 5])
        #expect(s.duration == 12)
        #expect(s.offsets == [0, 4, 7])
        #expect(s.boundaries == [4, 7])
        #expect(s.index(at: 0) == 0)
        #expect(s.index(at: 4) == 1)
        #expect(s.index(at: 12) == 2)
        #expect(s.fileTime(at: 8)?.seconds == 1)
        #expect(s.fileTime(at: 8)?.clip.path == "/tmp/2.mp4")
    }

    @Test func splittingMovesNothingAndKeepsReadingTheSameFrames() {
        var s = clips([4, 3])
        let made = s.split(at: 1.5)
        #expect(made)
        #expect(s.clips.count == 3)
        #expect(s.duration == 7)
        #expect(s.clips[1].start == 1.5)
        #expect(s.fileTime(at: 3)?.seconds == 3)
        let again = s.split(at: 1.5), close = s.split(at: 4.02)
        #expect(!again)                             // already a boundary
        #expect(!close)                             // too close to one
    }

    @Test func movingAClipCarriesItsCutsSpeedsAndFreezesWithIt() {
        let old = clips([4, 6])
        var new = old
        new.move(old.clips[1].id, to: 0)
        #expect(new.clips.map(\.duration) == [6, 4])
        var timeline = EditTimeline(sourceDuration: 10)
        timeline.cut(TimeSpan(1, 2))
        timeline.setSpeed(2, over: TimeSpan(5, 7))
        timeline.freeze(at: 8, duration: 1)
        let moved = timeline.remapped(SequenceRemap(from: old, to: new))
        #expect(moved.cuts == [TimeSpan(7, 8)])                      // the first clip now starts at 6
        #expect(moved.speeds.map(\.span) == [TimeSpan(1, 3)])
        #expect(moved.freezes.map(\.at) == [4])
        #expect(moved.boundaries == [6])
        #expect(abs(moved.editedDuration - timeline.editedDuration) < 0.001)
    }

    @Test func aStretchOverTwoClipsIsDividedWhenTheyAreSeparated() {
        let old = clips([4, 4, 4])
        var new = old
        new.move(old.clips[1].id, to: 3)
        let remap = SequenceRemap(from: old, to: new)
        #expect(remap.spans(TimeSpan(3, 5)) == [TimeSpan(3, 4), TimeSpan(8, 9)])
        #expect(remap.spans(TimeSpan(8, 12)) == [TimeSpan(4, 8)])
    }

    @Test func removingAClipTakesItsEditsAway() {
        let old = clips([4, 4])
        var new = old
        new.remove(old.clips[0].id)
        var timeline = EditTimeline(sourceDuration: 8)
        timeline.cut(TimeSpan(1, 2))
        timeline.cut(TimeSpan(5, 6))
        let result = timeline.remapped(SequenceRemap(from: old, to: new))
        #expect(result.sourceDuration == 4)
        #expect(result.cuts == [TimeSpan(1, 2)])
        #expect(result.boundaries.isEmpty)
    }

    @Test func aTrimStaysWithItsFootageWhenClipsMove() {
        let old = clips([4, 4])
        var new = old
        new.move(old.clips[1].id, to: 0)
        var timeline = EditTimeline(sourceDuration: 8)
        timeline.setTrim(TimeSpan(1, 7))
        let result = timeline.remapped(SequenceRemap(from: old, to: new))
        #expect(result.trim == TimeSpan(0, 8))
        #expect(result.cuts == [TimeSpan(3, 5)])                     // the old end of clip 2 and the old start of clip 1 meet
        #expect(abs(result.editedDuration - 6) < 0.001)
    }

    @Test func addingClipsShiftsWhatComesAfter() {
        let old = clips([4])
        var new = old
        new.insert([SequenceClip(path: "/tmp/intro.mp4", duration: 2)], at: 0)
        var timeline = EditTimeline(sourceDuration: 4)
        timeline.setSpeed(2, over: TimeSpan(0, 4))
        let result = timeline.remapped(SequenceRemap(from: old, to: new))
        #expect(result.speeds.map(\.span) == [TimeSpan(2, 6)])
        #expect(result.clips == [TimeSpan(0, 2), TimeSpan(2, 6)])
    }

    @Test func boundariesDivideTheClipsTheUserCanPick() {
        let old = clips([5])
        var new = old
        new.insert([SequenceClip(path: "/tmp/b.mp4", duration: 5)], at: 1)
        var timeline = EditTimeline(sourceDuration: 5).remapped(SequenceRemap(from: old, to: new))
        #expect(timeline.clips.count == 2)
        timeline.split(at: 7)
        #expect(timeline.clips == [TimeSpan(0, 5), TimeSpan(5, 7), TimeSpan(7, 10)])
        let onBoundary = timeline.split(at: 5)
        #expect(!onBoundary)
    }

    @Test func aStretchOfAFileIsFoundWhereverTheFileIsUsed() {
        var s = clips([4])
        s.split(at: 2)
        s.move(s.clips[1].id, to: 0)
        #expect(s.spans(ofFile: "/tmp/0.mp4", TimeSpan(1, 3)) == [TimeSpan(0, 1), TimeSpan(3, 4)])
    }

    @Test func labelsCaptionsZoomsAndLoudnessFollowTheirClip() {
        let old = clips([4, 4])
        var new = old
        new.move(old.clips[1].id, to: 0)
        let remap = SequenceRemap(from: old, to: new)
        let label = StudioAnnotation(kind: .text, span: TimeSpan(1, 2))
        #expect(remap.annotations([label]).map(\.span) == [TimeSpan(5, 6)])
        #expect(remap.captions([Caption(span: TimeSpan(5, 6), text: "a")]).map(\.span) == [TimeSpan(1, 2)])
        #expect(ZoomTrack(segments: [ZoomSegment(span: TimeSpan(0, 2), x: 0.5, y: 0.5)]).remapped(remap).segments.map(\.span) == [TimeSpan(4, 6)])
        var audio = StudioAudio()
        audio.setSectionVolume(0.5, track: 0, over: TimeSpan(4, 8))
        #expect(remap.audio(audio).sections.map(\.span) == [TimeSpan(0, 4)])
    }

    @Test func draggingAPiecesEdgeCutsAndBringsBackFootage() {
        var timeline = EditTimeline(sourceDuration: 10)
        timeline.split(at: 5)
        timeline.setEdge(of: TimeSpan(0, 5), start: false, to: 3)
        #expect(timeline.cuts == [TimeSpan(3, 5)])
        timeline.setEdge(of: TimeSpan(0, 3), start: false, to: 4)          // back out again, part of the way
        #expect(timeline.cuts == [TimeSpan(4, 5)])
        timeline.setEdge(of: TimeSpan(5, 10), start: true, to: 7)
        #expect(timeline.cuts == [TimeSpan(4, 5), TimeSpan(5, 7)] || timeline.cuts == [TimeSpan(4, 7)])
        timeline.setEdge(of: TimeSpan(7, 10), start: true, to: 0)          // brings back the cut before it, no further
        #expect(timeline.editedDuration > 9.9)
        timeline.setEdge(of: TimeSpan(0, 5), start: false, to: 0)          // never below the shortest piece
        #expect(timeline.clips.first?.duration ?? 0 >= EditTimeline.minimumPiece - 0.0001)
    }

    @Test func anEdgeCannotCrossIntoTheNextClipsFile() {
        let two = StudioSequence(clips: [SequenceClip(path: "/a", duration: 4), SequenceClip(path: "/b", duration: 4)])
        var timeline = EditTimeline(sourceDuration: 4).remapped(SequenceRemap(from: StudioSequence(clips: [two.clips[0]]), to: two))
        timeline.setEdge(of: TimeSpan(0, 4), start: false, to: 6)
        #expect(timeline.clips == [TimeSpan(0, 4), TimeSpan(4, 8)])
    }

    @Test func savedTimelinesFromBeforeClipsStillLoad() throws {
        let json = #"{"sourceDuration":4,"trim":{"start":0,"end":4},"cuts":[],"speeds":[],"splits":[]}"#
        let timeline = try JSONDecoder().decode(EditTimeline.self, from: Data(json.utf8))
        #expect(timeline.boundaries.isEmpty)
        #expect(timeline.clips == [TimeSpan(0, 4)])
    }
}
