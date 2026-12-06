import AVFoundation
import ImageIO
import Foundation
import RecordingEngine
import StudioEngine
import Testing
@testable import StudioUI

/// A fresh recording opened in Studio: saved into its folder, deleted, or kept for later, and what each leaves behind.
@MainActor
struct StudioRecordingTests {
    private struct Setup {
        let document: StudioDocument
        let master: URL
        let folder: URL
        let store: StudioProjectStore
        let saved: Saved
    }

    @MainActor final class Saved { var url: URL?; var bytes: Int64 = 0; var closed = 0 }

    private func open(name: String = "Recording 1") async throws -> Setup {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("studiorec-\(UUID().uuidString)")
        let folder = base.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let master = base.appendingPathComponent("master.mp4")
        try FileManager.default.copyItem(at: try await Footage.shared.clip(), to: master)
        let store = StudioProjectStore(directory: base.appendingPathComponent("store"))
        let saved = Saved()
        let document = StudioDocument(store: store)
        document.closeWindow = { saved.closed += 1 }
        document.load(recording: StudioRecording(files: [master], working: master, name: name, folder: folder, format: .mp4, gif: GIFOptions(),
                                                 summary: "1280 × 720 · 30 fps · H.264", warning: nil,
                                                 onSaved: { url, bytes in saved.url = url; saved.bytes = bytes }))
        #expect(await waitUntil { document.isLoaded })
        return Setup(document: document, master: master, folder: folder, store: store, saved: saved)
    }

    @Test func savingPutsTheFileInTheFolderThenRemovesTheRecordingAndItsEdits() async throws {
        let s = try await open()
        s.document.setTrim(start: 1, end: 4)
        s.document.close()                                              // flushes the edits to the store, as closing a window does
        let again = StudioDocument(store: s.store)
        again.closeWindow = { s.saved.closed += 1 }
        again.load(recording: StudioRecording(files: [s.master], working: s.master, name: "Recording 1", folder: s.folder, format: .mp4, gif: GIFOptions(),
                                              summary: "", warning: nil, onSaved: { url, bytes in s.saved.url = url; s.saved.bytes = bytes }))
        #expect(await waitUntil { again.isLoaded })
        #expect(abs(again.editedDuration - 3) < 0.1)                    // the edits came back
        #expect(again.isUnsavedRecording && again.canExport)
        again.saveRecording()
        #expect(await waitUntil { s.saved.url != nil })
        let url = try #require(s.saved.url)
        #expect(url == s.folder.appendingPathComponent("Recording 1.mp4"))
        #expect(abs(try await AVURLAsset(url: url).load(.duration).seconds - 3) < 0.2)
        #expect(s.saved.bytes == FileSizeText.size(of: url) && s.saved.bytes > 0)
        #expect(!FileManager.default.fileExists(atPath: s.master.path))          // the recording is gone once saved
        #expect(s.store.load(for: s.master, duration: 6) == nil)                  // and so are its edits
        #expect(s.saved.closed == 1 && !again.isUnsavedRecording)
        again.close()
        #expect(s.store.load(for: s.master, duration: 6) == nil)                  // closing the window does not write them back
    }

    @Test func theFolderIsMadeWhenItDoesNotExistYet() async throws {
        let s = try await open()
        try FileManager.default.removeItem(at: s.folder)
        s.document.saveRecording()
        #expect(await waitUntil { s.saved.url != nil })
        #expect(s.saved.url.map { FileManager.default.fileExists(atPath: $0.path) } == true)
    }

    @Test func aSecondSaveNeverReplacesTheFirst() async throws {
        let s = try await open()
        try Data("earlier".utf8).write(to: s.folder.appendingPathComponent("Recording 1.mp4"))
        s.document.saveRecording()
        #expect(await waitUntil { s.saved.url != nil })
        #expect(s.saved.url?.lastPathComponent == "Recording 1 2.mp4")
        #expect(try Data(contentsOf: s.folder.appendingPathComponent("Recording 1.mp4")) == Data("earlier".utf8))
    }

    @Test func deletingRemovesEverythingAndClosesTheWindow() async throws {
        let s = try await open()
        s.document.split()
        s.document.discardRecording()
        #expect(!FileManager.default.fileExists(atPath: s.master.path))
        #expect(s.saved.closed == 1 && s.saved.url == nil && !s.document.isUnsavedRecording)
        s.document.close()
        #expect(s.store.load(for: s.master, duration: 6) == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: s.folder.path).isEmpty)
    }

    @Test func keepingForLaterLeavesTheRecordingAndItsEditsForTheNextLaunch() async throws {
        let s = try await open()
        s.document.setTrim(start: 2)
        s.document.keepRecordingForLater()
        s.document.close()
        #expect(FileManager.default.fileExists(atPath: s.master.path))
        #expect(s.store.load(for: s.master, duration: 6) != nil)
        #expect(!s.document.isUnsavedRecording && s.saved.closed == 0)
    }

    @Test func theFileSizeIsExactWhenCopiedAndAnEstimateWhenReEncoded() async throws {
        let s = try await open()
        let source = FileSizeText.size(of: s.master)
        #expect(s.document.estimatedExportBytes == source && s.document.estimateIsExact)
        s.document.setTrim(start: 0, end: 3)
        let half = try #require(s.document.estimatedExportBytes)
        #expect(!s.document.estimateIsExact && half > 0)
        s.document.exportFormat = .gif
        #expect(s.document.estimatedExportBytes == nil)                           // a GIF's size cannot be told ahead
        s.document.exportFormat = .mp4
        s.document.exportQuality = .smaller
        let smaller = try #require(s.document.estimatedExportBytes)
        #expect(smaller < half)
        s.document.close()
    }

    @Test func aSavedRecordingIsRememberedByItsFinalPlaceNotItsTemporaryFile() async throws {
        let s = try await open()
        let recents = RecentVideos(file: s.store.directory.appendingPathComponent("recent.json"))
        #expect(recents.items().isEmpty)                                          // while it is a temporary file it is not listed
        s.document.saveRecording()
        #expect(await waitUntil { s.saved.url != nil })
        #expect(recents.items().map(\.path) == [s.saved.url!.standardizedFileURL.path])
    }

    @Test func openingAVideoRemembersItAndTheDemoIsNeverListed() async throws {
        let store = StudioProjectStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("studioui-recent-\(UUID().uuidString)"))
        let document = StudioDocument(store: store)
        document.loadDemo()
        #expect(await waitUntil { document.isLoaded })
        #expect(document.recentVideos().isEmpty)
        let clip = try await Footage.shared.clip()
        document.load(url: clip)
        #expect(await waitUntil { document.recentVideos().count == 1 })
        #expect(document.recentVideos().first?.path == clip.standardizedFileURL.path)
        document.clearRecentVideos()
        #expect(document.recentVideos().isEmpty)
        document.close()
    }

    @Test func theGIFFrameRateAndWidthChosenInStudioAreUsed() async throws {
        let document = try await openDocument()
        document.setTrim(start: 0, end: 2)
        document.exportFormat = .gif
        var frames: [Int: Int] = [:]
        var width = 0
        for fps in [8, 20] {
            document.gifOptions = GIFOptions(frameRate: fps, maximumWidth: 480)
            let out = FileManager.default.temporaryDirectory.appendingPathComponent("studio-gif-\(UUID().uuidString).gif")
            defer { try? FileManager.default.removeItem(at: out) }
            document.export(to: out)
            #expect(await waitUntil { if case .done = document.exportState { true } else { false } })
            let source = try #require(CGImageSourceCreateWithURL(out as CFURL, nil))
            frames[fps] = CGImageSourceGetCount(source)
            width = (CGImageSourceCreateImageAtIndex(source, 0, nil)?.width) ?? 0
            document.dismissExportResult()
        }
        #expect(abs((frames[8] ?? 0) - 16) <= 2 && abs((frames[20] ?? 0) - 40) <= 3, "frames at 8 and 20 fps: \(frames)")
        #expect(width == 480)
        document.close()
    }

    @Test func anOrdinaryVideoIsNotARecordingAndSaveDoesNothing() async throws {
        let document = try await openDocument()
        #expect(!document.isUnsavedRecording && document.recording == nil)
        document.saveRecording()
        #expect(!document.isExporting)
        document.discardRecording()
        #expect(document.isLoaded)
        document.close()
    }
}
