import Foundation
import Testing
@testable import StudioEngine

struct StudioTimelineTests {
    private func timeline(_ seconds: Double = 20) -> EditTimeline { EditTimeline(sourceDuration: seconds) }

    @Test func aFreshTimelineIsTheWholeVideoUnedited() {
        let t = timeline()
        #expect(t.isUnedited && t.keptSpans == [TimeSpan(0, 20)] && t.editedDuration == 20)
        #expect(t.mapping.pieces.count == 1)
    }

    @Test func cuttingClosesTheGapAndShortensTheVideo() {
        var t = timeline()
        t.cut(TimeSpan(5, 8))
        #expect(t.keptSpans == [TimeSpan(0, 5), TimeSpan(8, 20)])
        #expect(t.editedDuration == 17 && !t.isUnedited)
        let m = t.mapping
        #expect(m.editedTime(forSource: 4) == 4 && m.editedTime(forSource: 9) == 6)      // 9 s original is 6 s edited
        #expect(m.sourceTime(forEdited: 6) == 9 && m.sourceTime(forEdited: 4) == 4)
        #expect(m.editedTime(forSource: 6) == 5)                                         // a cut-out moment lands where the video resumes
        #expect(m.isKept(source: 4) && !m.isKept(source: 6))
    }

    @Test func overlappingAndTouchingCutsBecomeOne() {
        var t = timeline()
        t.cut(TimeSpan(2, 4)); t.cut(TimeSpan(3, 6)); t.cut(TimeSpan(6, 7))
        #expect(t.cuts == [TimeSpan(2, 7)])
    }

    @Test func aCutCanBePutBack() {
        var t = timeline()
        t.cut(TimeSpan(5, 8))
        t.restore(at: 6)
        #expect(t.isUnedited)
    }

    @Test func speedChangesLengthAndItsMappingIsExact() {
        var t = timeline()
        t.setSpeed(2, over: TimeSpan(4, 10))        // 6 s become 3 s
        #expect(t.editedDuration == 17)
        let m = t.mapping
        #expect(m.pieces.map(\.factor) == [1, 2, 1])
        #expect(m.editedTime(forSource: 10) == 7 && m.editedTime(forSource: 12) == 9)
        #expect(m.sourceTime(forEdited: 5.5) == 7)  // halfway through the sped-up part
        t.setSpeed(0.5, over: TimeSpan(0, 2))
        #expect(t.editedDuration == 19)
    }

    @Test func settingASpeedOverAnotherReplacesItAndSplitsWhatIsLeft() {
        var t = timeline()
        t.setSpeed(2, over: TimeSpan(2, 12))
        t.setSpeed(4, over: TimeSpan(5, 8))
        #expect(t.speeds.map(\.factor) == [2, 4, 2])
        #expect(t.speeds.map(\.span) == [TimeSpan(2, 5), TimeSpan(5, 8), TimeSpan(8, 12)])
        t.setSpeed(1, over: TimeSpan(5, 8))         // back to normal
        #expect(t.speeds.map(\.span) == [TimeSpan(2, 5), TimeSpan(8, 12)])
    }

    @Test func neighbouringStretchesAtTheSameSpeedAreJoined() {
        var t = timeline()
        t.setSpeed(2, over: TimeSpan(2, 4)); t.setSpeed(2, over: TimeSpan(4, 6))
        #expect(t.speeds.count == 1 && t.speeds[0].span == TimeSpan(2, 6))
    }

    @Test func speedIsKeptWithinTheAllowedRange() {
        var t = timeline()
        t.setSpeed(100, over: TimeSpan(0, 5)); t.setSpeed(0.01, over: TimeSpan(5, 10))
        #expect(t.speeds.map(\.factor) == [10, 0.25])
    }

    @Test func trimmingRemovesAnythingOutsideAndKeepsEditsInside() {
        var t = timeline()
        t.cut(TimeSpan(1, 3)); t.cut(TimeSpan(10, 12))
        t.setTrim(TimeSpan(2, 11))
        #expect(t.cuts == [TimeSpan(2, 3), TimeSpan(10, 11)])
        #expect(t.keptSpans == [TimeSpan(3, 10)] && t.editedDuration == 7)
        t.setTrim(TimeSpan(5, 5.01))                // too short: ignored
        #expect(t.trim == TimeSpan(2, 11))
    }

    @Test func splittingMakesSelectableClipsWithoutChangingTheResult() {
        var t = timeline()
        #expect(t.split(at: 8) && t.split(at: 14))
        #expect(t.clips == [TimeSpan(0, 8), TimeSpan(8, 14), TimeSpan(14, 20)])
        #expect(t.editedDuration == 20 && t.isUnedited == true)
        #expect(!t.split(at: 8.02) && !t.split(at: 0.05))     // would leave a sliver
        #expect(t.clip(at: 9) == TimeSpan(8, 14) && t.clip(at: 20) == TimeSpan(14, 20))
    }

    @Test func deletingAClipIsACutOfExactlyThatClip() {
        var t = timeline()
        t.split(at: 8); t.split(at: 14)
        if let middle = t.clip(at: 10) { t.cut(middle) }
        #expect(t.clips == [TimeSpan(0, 8), TimeSpan(14, 20)] && t.editedDuration == 14)
    }

    @Test func cuttingOutASplitForgetsIt() {
        var t = timeline()
        t.split(at: 10)
        t.cut(TimeSpan(8, 12))
        #expect(t.splits.isEmpty)
    }

    @Test func aCutThroughASpeedChangeKeepsTheRestAtItsSpeed() {
        var t = timeline()
        t.setSpeed(2, over: TimeSpan(4, 12))
        t.cut(TimeSpan(6, 8))
        let m = t.mapping
        #expect(m.pieces.map(\.factor) == [1, 2, 2, 1] || m.pieces.map(\.factor) == [1, 2, 1])
        #expect(abs(m.duration - (4 + 2 / 2 + 4 / 2 + 8)) < 0.0001)
    }

    @Test func everythingCutLeavesAnEmptyVideo() {
        var t = timeline()
        t.cut(TimeSpan(0, 20))
        #expect(t.keptSpans.isEmpty && t.editedDuration == 0 && t.mapping.pieces.isEmpty)
        #expect(t.mapping.sourceTime(forEdited: 3) == 0)
    }

    @Test func theTimelineSurvivesSavingAndLoading() throws {
        var t = timeline()
        t.cut(TimeSpan(3, 5)); t.setSpeed(2, over: TimeSpan(8, 12)); t.split(at: 15); t.setTrim(TimeSpan(1, 19))
        let data = try JSONEncoder().encode(t)
        #expect(try JSONDecoder().decode(EditTimeline.self, from: data) == t)
    }
}

struct StudioProjectStoreTests {
    private func store() -> StudioProjectStore {
        StudioProjectStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("studio-store-\(UUID().uuidString)"))
    }
    private let video = URL(fileURLWithPath: "/tmp/some recording.mov")

    @Test func editsComeBackWhenTheSameVideoIsOpenedAgain() {
        let s = store()
        var t = EditTimeline(sourceDuration: 12)
        t.cut(TimeSpan(2, 4)); t.setSpeed(2, over: TimeSpan(6, 9)); t.split(at: 10)
        s.save(t, for: video)
        #expect(s.load(for: video, duration: 12) == t)
    }

    @Test func aVideoThatChangedLengthDoesNotGetEditsThatNoLongerFit() {
        let s = store()
        var t = EditTimeline(sourceDuration: 12)
        t.cut(TimeSpan(2, 4))
        s.save(t, for: video)
        #expect(s.load(for: video, duration: 20) == nil)
        #expect(s.load(for: URL(fileURLWithPath: "/tmp/other.mov"), duration: 12) == nil)
    }

    @Test func undoingEverythingForgetsTheSavedFile() {
        let s = store()
        var t = EditTimeline(sourceDuration: 12)
        t.cut(TimeSpan(2, 4))
        s.save(t, for: video)
        s.save(EditTimeline(sourceDuration: 12), for: video)
        #expect(s.load(for: video, duration: 12) == nil)
    }

    @Test func aDamagedOrNewerFileIsIgnoredNotTrusted() throws {
        let s = store()
        var t = EditTimeline(sourceDuration: 12)
        t.cut(TimeSpan(2, 4))
        s.save(t, for: video)
        let file = s.url(for: video)
        try Data("not json".utf8).write(to: file)
        #expect(s.load(for: video, duration: 12) == nil)
        var newer = StudioProject(sourcePath: video.standardizedFileURL.path, sourceDuration: 12, timeline: t)
        newer.version = 99
        try JSONEncoder().encode(newer).write(to: file)
        #expect(s.load(for: video, duration: 12) == nil)
    }
}

struct StudioFreezeTests {
    @Test func aHeldPictureAddsItsLengthAndShowsTheSameMomentThroughout() {
        var timeline = EditTimeline(sourceDuration: 10)
        let added = timeline.freeze(at: 4, duration: 2)
        #expect(added)
        #expect(!timeline.isUnedited && timeline.freezes.count == 1)
        let mapping = timeline.mapping
        #expect(abs(mapping.duration - 12) < 0.001)
        #expect(abs(mapping.sourceTime(forEdited: 3.9) - 3.9) < 0.001)
        for t in [4.2, 5.0, 5.9] { #expect(abs(mapping.sourceTime(forEdited: t) - 4) < 0.05, "held at \(t)") }
        #expect(abs(mapping.sourceTime(forEdited: 7) - 5) < 0.05)                 // after the hold, the video carries on from where it stopped
        #expect(mapping.pieces.filter(TimelineMapping.isHold).count == 1)
    }

    @Test func holdsFollowCutsTrimsAndSpeedAndAreRemovedWhenTheirPictureIsGone() {
        var timeline = EditTimeline(sourceDuration: 20)
        timeline.freeze(at: 5, duration: 3); timeline.freeze(at: 12, duration: 1)
        timeline.cut(TimeSpan(4, 6))                                              // takes the first one out
        #expect(timeline.freezes.map(\.at) == [12])
        timeline.setSpeed(2, over: TimeSpan(10, 14))                              // the hold itself keeps its length at any speed
        #expect(abs(timeline.mapping.duration - (20 - 2 - 2 + 1)) < 0.01)        // 20 s - 2 cut - 2 saved by 2x + 1 held
        timeline.setTrim(TimeSpan(13, 20))
        #expect(timeline.freezes.isEmpty)
        var edge = EditTimeline(sourceDuration: 10)
        let atEnd = edge.freeze(at: 10, duration: 1), before = edge.freeze(at: -1, duration: 1)
        #expect(!atEnd && !before)
    }

    @Test func freezesAreEditableAndSavedProjectsWithoutThemStillLoad() throws {
        var timeline = EditTimeline(sourceDuration: 10)
        timeline.freeze(at: 2, duration: 1); timeline.freeze(at: 2.05, duration: 4)       // too close: replaces
        #expect(timeline.freezes.count == 1 && timeline.freezes[0].duration == 4)
        let id = timeline.freezes[0].id
        timeline.setFreezeLength(99, for: id); #expect(timeline.freezes[0].duration == Freeze.longest)
        #expect(try JSONDecoder().decode(EditTimeline.self, from: try JSONEncoder().encode(timeline)) == timeline)
        let old = #"{"sourceDuration":10,"trim":{"start":0,"end":10},"cuts":[],"speeds":[],"splits":[]}"#
        #expect(try JSONDecoder().decode(EditTimeline.self, from: Data(old.utf8)).freezes.isEmpty)
        timeline.removeFreeze(id); #expect(timeline.isUnedited)
    }
}
