import AVFoundation
import AppKit
import Foundation
import RecordingEngine
import StudioEngine
import SwiftUI
import Testing
@testable import StudioUI

/// One short demo video for all tests. Made once even when several tests ask at the same moment (an actor lets other callers in while it
/// waits, so without the shared task each would make its own copy, and tests would not agree on which file they were using).
actor Footage {
    static let shared = Footage()
    private var making: Task<URL, Error>?
    func clip() async throws -> URL {
        if let making { return try await making.value }
        let task = Task { () -> URL in
            let made = FileManager.default.temporaryDirectory.appendingPathComponent("studioui-\(UUID().uuidString).mp4")
            try await DemoClip.generate(to: made, seconds: 6)
            return made
        }
        making = task
        return try await task.value
    }
}

@MainActor
/// Polls until true. The ceiling is generous because other suites in the same process can hold the main thread for a minute at a time;
/// it costs nothing when the machine is idle, since it returns the moment the condition holds.
func waitUntil(_ seconds: Double = 90, _ condition: @MainActor () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(nanoseconds: 50_000_000)
    }
    return condition()
}

@MainActor
func openDocument(store: StudioProjectStore? = nil) async throws -> StudioDocument {
    let document = StudioDocument(store: store ?? StudioProjectStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("studioui-store-\(UUID().uuidString)")))
    document.load(url: try await Footage.shared.clip())
    #expect(await waitUntil { document.isLoaded })
    return document
}

@MainActor
struct StudioDocumentTests {
    @Test func aNewWindowIsEmptyAndNothingBreaksWithoutAVideo() {
        let document = StudioDocument()
        #expect(document.phase == .empty && !document.canExport && !document.hasEdits)
        document.split(); document.deleteSelection(); document.undo(); document.redo(); document.togglePlay(); document.seek(toSource: 3); document.setSpeed(2)
        #expect(document.phase == .empty && document.timeline.isUnedited)
    }

    @Test func openingAVideoShowsItsLengthPicturesAndASmallEditedStart() async throws {
        let document = try await openDocument()
        #expect(abs(document.timeline.sourceDuration - 6) < 0.1 && document.videoSize == DemoClip.size && !document.isDemo)
        #expect(await waitUntil { document.thumbnails.count == 36 })
        #expect(abs(document.editedDuration - 6) < 0.1 && document.playhead == 0 && !document.canUndo)
        document.close()
    }

    @Test func aFileThatIsNotAVideoIsRefusedInWordsAndTheWindowStaysUsable() async throws {
        let document = StudioDocument(store: StudioProjectStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("studioui-store-\(UUID().uuidString)")))
        let bad = FileManager.default.temporaryDirectory.appendingPathComponent("nope-\(UUID().uuidString).mov")
        try Data("this is not a movie".utf8).write(to: bad)
        defer { try? FileManager.default.removeItem(at: bad) }
        document.load(url: bad)
        #expect(await waitUntil { if case .failed = document.phase { true } else { false } })
        if case .failed(let why) = document.phase { #expect(!why.isEmpty) }
        document.load(url: try await Footage.shared.clip())
        #expect(await waitUntil { document.isLoaded })
        document.close()
    }

    @Test func splitThenDeleteCutsExactlyThatClipAndUndoBringsItBack() async throws {
        let document = try await openDocument()
        document.seek(toSource: 2); document.split()
        document.seek(toSource: 4); document.split()
        #expect(document.timeline.clips.count == 3)
        document.seek(toSource: 3)
        document.selectedClip = document.timeline.clip(at: 3)
        document.deleteSelection()
        #expect(document.timeline.cuts == [TimeSpan(2, 4)] && abs(document.editedDuration - 4) < 0.15)
        #expect(document.playhead == 4, "after a delete the playhead sits where the video resumes")
        document.undo()
        #expect(document.timeline.cuts.isEmpty && abs(document.editedDuration - 6) < 0.15 && document.canRedo)
        document.redo()
        #expect(document.timeline.cuts == [TimeSpan(2, 4)])
        document.close()
    }

    @Test func theLastOfTheVideoCannotBeDeletedAway() async throws {
        let document = try await openDocument()
        document.deleteSelection()           // the one clip is the whole video
        #expect(document.timeline.cuts.isEmpty && document.editedDuration > 5.9)
        document.close()
    }

    @Test func speedAppliesToThePickedClipOrTheWholeVideo() async throws {
        let document = try await openDocument()
        document.seek(toSource: 3); document.split()
        document.selectedClip = document.timeline.clip(at: 4.5)
        document.setSpeed(2)
        #expect(document.timeline.speeds.map(\.span) == [TimeSpan(3, 6)] && abs(document.editedDuration - 4.5) < 0.15)
        #expect(document.currentSpeed == 2)
        document.selectedClip = nil
        document.setSpeed(1)
        #expect(document.timeline.speeds.isEmpty && abs(document.editedDuration - 6) < 0.15)
        document.close()
    }

    @Test func seekingIntoACutShowsWhereTheVideoResumes() async throws {
        let document = try await openDocument()
        document.seek(toSource: 2); document.split(); document.seek(toSource: 4); document.split()
        document.selectedClip = document.timeline.clip(at: 3); document.deleteSelection()
        document.seek(toSource: 3)                                   // inside the cut
        #expect(await waitUntil { abs(document.player.currentTime().seconds - 2) < 0.1 }, "the picture should be the one at edited 2.0 s, but is at \(document.player.currentTime().seconds)")
        #expect(document.playhead == 3)
        document.close()
    }

    @Test func playingMovesThePlayheadAndPausingStopsIt() async throws {
        let document = try await openDocument()
        document.togglePlay()
        #expect(document.isPlaying)
        #expect(await waitUntil { document.playhead > 0.4 }, "the playhead did not move: \(document.playhead)")
        document.togglePlay()
        #expect(!document.isPlaying)
        let stopped = document.playhead
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(abs(document.playhead - stopped) < 0.05)
        document.close()
    }

    @Test func playingSkipsACutInsteadOfShowingIt() async throws {
        let document = try await openDocument()
        document.seek(toSource: 1); document.split(); document.seek(toSource: 5); document.split()
        document.selectedClip = document.timeline.clip(at: 3); document.deleteSelection()    // cut 1...5
        document.seek(toSource: 0.5)
        document.togglePlay()
        #expect(await waitUntil { document.playhead > 5.0 }, "the playhead stayed at \(document.playhead)")
        #expect(document.playhead < 6.05)
        document.pause()
        document.close()
    }

    @Test func editsAreSavedAndComeBackWhenTheSameVideoIsOpenedAgain() async throws {
        let store = StudioProjectStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("studioui-store-\(UUID().uuidString)"))
        let first = try await openDocument(store: store)
        first.seek(toSource: 1); first.split(); first.seek(toSource: 2); first.split()
        first.selectedClip = first.timeline.clip(at: 1.5); first.deleteSelection()
        let edited = first.timeline
        first.close()                                               // closing saves at once
        let second = try await openDocument(store: store)
        let files = (try? FileManager.default.contentsOfDirectory(atPath: store.directory.path)) ?? []
        let url = try await Footage.shared.clip()
        let direct = store.load(for: url, duration: second.timeline.sourceDuration)
        let raw = files.first.flatMap { try? String(contentsOf: store.directory.appendingPathComponent($0), encoding: .utf8) } ?? "no file"
        var why = "no file"
        if let name = files.first, let data = try? Data(contentsOf: store.directory.appendingPathComponent(name)) {
            do {
                let project = try JSONDecoder().decode(StudioProject.self, from: data)
                why = "decoded ok; version \(project.version) (max \(StudioProject.currentVersion)); path saved [\(project.sourcePath)] vs now [\(url.standardizedFileURL.path)] equal \(project.sourcePath == url.standardizedFileURL.path); duration saved \(project.sourceDuration) vs \(second.timeline.sourceDuration)"
            } catch { why = "DECODE FAILED: \(error)" }
        }
        #expect(direct == edited, "\(why). direct load now: \(direct == nil ? "nil" : "ok"); source duration in second \(second.timeline.sourceDuration) phase \(second.phase); file starts \(raw.prefix(260))")
        #expect(second.timeline == edited, "saved files \(files); got cuts \(second.timeline.cuts) splits \(second.timeline.splits); wanted cuts \(edited.cuts) splits \(edited.splits)")
        #expect(abs(second.editedDuration - 5) < 0.15)
        second.resetAllEdits()
        second.close()
        let third = try await openDocument(store: store)
        #expect(third.timeline.isUnedited, "undoing everything should forget the saved edits")
        third.close()
    }

    @Test func exportingFromTheWindowWritesTheEditedVideoAndReportsIt() async throws {
        let document = try await openDocument()
        document.seek(toSource: 2); document.split(); document.seek(toSource: 3); document.split()
        document.selectedClip = document.timeline.clip(at: 2.5); document.deleteSelection()
        document.exportFormat = .mp4
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("studioui-out-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: out) }
        #expect(document.canExport)
        document.export(to: out)
        #expect(document.isExporting)
        #expect(await waitUntil(120) { if case .done = document.exportState { true } else { false } }, "export ended as \(document.exportState)")
        if case .done(let url, let bytes) = document.exportState { #expect(url == out && bytes > 10_000) }
        let length = try await AVURLAsset(url: out).load(.duration).seconds
        #expect(abs(length - 5) < 0.2)
        document.close()
    }

    @Test func aTrimMakesTheVideoShorterAndResetPutsItBack() async throws {
        let document = try await openDocument()
        document.setTrim(start: 1, end: 4)
        #expect(abs(document.editedDuration - 3) < 0.15 && document.hasEdits)
        document.resetTrim()
        #expect(abs(document.editedDuration - 6) < 0.15)
        document.close()
    }
}

struct SaveOrderTests {
    @Test func aStaleSaveNeverLandsAfterTheFinalOne() async throws {
        let store = StudioProjectStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("studioui-order-\(UUID().uuidString)"))
        let video = URL(fileURLWithPath: "/tmp/order-test.mov")
        var old = EditTimeline(sourceDuration: 10); old.cut(TimeSpan(1, 2))
        var latest = EditTimeline(sourceDuration: 10); latest.cut(TimeSpan(5, 6))
        for round in 0..<300 {
            let gate = SaveGate()
            gate.schedule(after: round % 3 == 0 ? 0 : 0.001) { [old] in store.save(old, for: video) }     // about to run, as the flush happens
            if round % 2 == 0 { try await Task.sleep(nanoseconds: 1_000_000) }
            gate.flush { [latest] in store.save(latest, for: video) }
            try await Task.sleep(nanoseconds: 3_000_000)                                       // let anything still queued run
            #expect(store.load(for: video, duration: 10) == latest, "round \(round): the older edits overwrote the newer ones")
        }
    }
}
