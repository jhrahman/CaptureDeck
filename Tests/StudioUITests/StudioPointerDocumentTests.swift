import AVFoundation
import Foundation
import RecordingEngine
import StudioEngine
import Testing
@testable import StudioUI

@MainActor
struct StudioPointerDocumentTests {
    @Test func aRecordingWithAPointerLoadsItDrawsItAndSavesWithItThenLeavesNothingBehind() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("studiopointer-\(UUID().uuidString)")
        let folder = base.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let master = base.appendingPathComponent("master.mov")
        try FileManager.default.copyItem(at: try await Footage.shared.clip(), to: master)
        let pointerFile = PointerTrack.file(for: master)
        try PointerTrack(duration: 6, samples: [.init(time: 0, x: 0.3, y: 0.3), .init(time: 6, x: 0.6, y: 0.6)], clicks: [.init(time: 2, x: 0.4, y: 0.4)]).write(to: pointerFile)
        var savedURL: URL?
        let document = StudioDocument(store: StudioProjectStore(directory: base.appendingPathComponent("store")))
        document.load(recording: StudioRecording(files: [master, pointerFile], working: master, pointer: pointerFile, name: "Rec", folder: folder, format: .mp4,
                                                 gif: GIFOptions(), summary: "", warning: nil, onSaved: { url, _ in savedURL = url }))
        #expect(await waitUntil { document.isLoaded })
        #expect(document.pointerTrack?.samples.count == 2 && document.pointerTrack?.clicks.count == 1)
        #expect(await waitUntil { document.player.currentItem?.videoComposition != nil })      // the preview draws it
        #expect(!document.estimateIsExact)                                                       // so the file is redrawn, never copied

        document.setPointerStyle(PointerStyle(visible: false))
        #expect(await waitUntil { document.player.currentItem?.videoComposition == nil && !document.isUpdating })
        #expect(document.estimateIsExact && document.hasEdits)
        document.setPointerStyle(PointerStyle(size: 3))
        #expect(await waitUntil { document.player.currentItem?.videoComposition != nil && !document.isUpdating })

        document.saveRecording()
        #expect(await waitUntil { savedURL != nil })
        #expect(abs(try await AVURLAsset(url: try #require(savedURL)).load(.duration).seconds - 6) < 0.3)
        #expect(!FileManager.default.fileExists(atPath: master.path) && !FileManager.default.fileExists(atPath: pointerFile.path))
    }

    @Test func aVideoOpenedFromAFileHasNoPointerAndNoPointerControls() async throws {
        let document = try await openDocument()
        #expect(document.pointerTrack == nil)
        document.setPointerStyle(PointerStyle(size: 3))
        #expect(document.pointerStyle == PointerStyle())
    }
}
