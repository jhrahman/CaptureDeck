import Foundation
import RecordingEngine
import StudioEngine
import Testing
@testable import StudioUI

/// Every action says what it did, or why it could not, and every change can be taken back.
@MainActor
struct StudioFeedbackTests {
    @Test func actionsThatCannotBeDoneSayWhy() async throws {
        let document = try await openDocument()
        document.deleteSelection()
        #expect(document.notice?.tone == .warning && document.notice?.text.contains("only clip") == true)
        document.split()                                                   // at 0, the edge of the clip
        #expect(document.notice?.tone == .warning && !document.canUndo)
        document.seek(toSource: 5); document.setTrim(end: 1); document.seek(toSource: 3); document.setTrim(start: 3)
        #expect(document.notice?.tone == .warning && document.notice?.text.contains("before the end") == true)
        document.jumpToMarker(forward: true)
        #expect(document.notice?.text == "This video has no markers.")
        document.close()
    }

    @Test func actionsSayWhatTheyDidAndOfferUndo() async throws {
        let document = try await openDocument()
        document.seek(toSource: 2); document.split()
        #expect(document.notice?.tone == .done && document.notice?.offersUndo == true && document.notice?.text.contains("2 clips") == true)
        document.deleteSelection()
        #expect(document.notice?.text.hasPrefix("Removed 4.0 s") == true, "got \(document.notice?.text ?? "nothing")")
        document.undo()
        #expect(document.notice?.text == "Undid: Delete clip")
        document.redo()
        #expect(document.notice?.text == "Redid: Delete clip")
        document.close()
    }

    @Test func speedActsOnTheSameClipAsDeleteUnlessAskedForAll() async throws {
        let document = try await openDocument()
        document.seek(toSource: 3); document.split()
        document.selectedClip = nil
        document.seek(toSource: 1)
        #expect(document.activeClipName == "Clip 1 of 2")
        document.setSpeed(2)
        #expect(document.timeline.speeds.map(\.span) == [TimeSpan(0, 3)], "only the clip under the playhead")
        document.setSpeed(4, wholeVideo: true)
        #expect(document.timeline.speeds.map(\.span) == [TimeSpan(0, 6)] && document.timeline.speeds.first?.factor == 4)
        document.close()
    }

    @Test func undoCoversEverythingNotOnlyTheTiming() async throws {
        let document = try await openDocument()
        document.addAnnotation(.text); document.addZoomAtPlayhead(); document.setOriginalVolume(0.5)
        #expect(document.annotations.count == 1 && document.zoomTrack.segments.count == 1 && document.audio.originalVolume == 0.5)
        document.resetAllEdits()
        #expect(document.annotations.isEmpty && document.zoomTrack.isEmpty && document.audio.isDefault)
        document.undo()                                                    // one step brings all of it back
        #expect(document.annotations.count == 1 && document.zoomTrack.segments.count == 1 && document.audio.originalVolume == 0.5)
        document.undo(); document.undo(); document.undo()
        #expect(document.annotations.isEmpty && document.zoomTrack.isEmpty && document.audio.isDefault && !document.canUndo)
        document.redo()
        #expect(document.annotations.count == 1)
        document.close()
    }

    @Test func aMusicFileThatCannotBeUsedDoesNotTakeTheVideoDown() async throws {
        let document = try await openDocument()
        document.setMusic(URL(fileURLWithPath: "/nowhere/missing-song.m4a"))
        #expect(await waitUntil { document.musicProblem != nil })
        #expect(document.isLoaded && document.player.currentItem != nil)
        document.export(to: FileManager.default.temporaryDirectory.appendingPathComponent("never-\(UUID().uuidString).mp4"))
        if case .failed(let why) = document.exportState { #expect(why.contains("music")) } else { Issue.record("export should say the music is missing") }
        document.setMusic(nil)
        #expect(document.musicProblem == nil)
        document.close()
    }

    @Test func theSizeShownBeforeExportingFollowsTheChoices() async throws {
        let document = try await openDocument()
        let own = document.exportSize()
        document.exportScale = .p2160
        #expect(document.exportSize().height == 2160 && document.enlarges(.p2160) && !document.enlarges(.original))
        let big = try #require(document.estimatedExportBytes)
        document.exportScale = .p480
        let small = try #require(document.estimatedExportBytes)
        #expect(document.exportSize().height == 480 && small < big)
        document.exportScale = .original
        #expect(document.exportSize() == own)
        document.exportFormat = .gif
        #expect(document.exportSize().width <= Double(document.gifOptions.maximumWidth) && document.estimatedExportBytes == nil)
        let wide = try #require(await document.measureExportBytes())
        let before = document.sizeKey
        document.gifOptions.maximumWidth = 480
        #expect(document.sizeKey != before, "a new GIF width must be measured again")
        let narrow = try #require(await document.measureExportBytes())
        #expect(narrow < wide)
        document.close()
    }
}
