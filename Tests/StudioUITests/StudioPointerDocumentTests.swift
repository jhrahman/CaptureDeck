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

@MainActor
struct StudioZoomDocumentTests {
    @Test func zoomsComeFromClicksOrTheButtonAreKeptAndShowInThePreviewAndTheEstimate() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("studiozoom-\(UUID().uuidString)")
        let store = StudioProjectStore(directory: base)
        let document = try await openDocument(store: store)
        #expect(document.zoomTrack.isEmpty && document.estimateIsExact)
        document.autoZoom()                                                    // a plain video has no recorded clicks
        #expect(document.zoomTrack.isEmpty && document.zoomMessage != nil)

        document.seek(toSource: 2)
        document.zoomScale = 3
        document.addZoomAtPlayhead()
        #expect(document.zoomTrack.segments.count == 1 && document.zoomTrack.segments[0].scale == 3 && document.hasEdits)
        #expect(await waitUntil { document.player.currentItem?.videoComposition != nil && !document.isUpdating })
        #expect(!document.estimateIsExact)

        document.close()                                                       // the zooms are kept with the video
        let again = StudioDocument(store: store)
        again.load(url: try #require(document.sourceURL))
        #expect(await waitUntil { again.isLoaded })
        #expect(again.zoomTrack == document.zoomTrack)

        let id = try #require(again.zoomTrack.segments.first?.id)
        again.removeZoom(id)
        #expect(again.zoomTrack.isEmpty)
        #expect(await waitUntil { again.player.currentItem?.videoComposition == nil && !again.isUpdating })
        again.addZoomAtPlayhead(); again.resetAllEdits()
        #expect(again.zoomTrack.isEmpty && !again.hasEdits)
    }
}

@MainActor
struct StudioWebcamDocumentTests {
    @Test func aRecordingWithACameraShowsItEditsItSavesWithItAndLeavesNothingBehind() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("studiocam-\(UUID().uuidString)")
        let folder = base.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let master = base.appendingPathComponent("master.mov")
        try FileManager.default.copyItem(at: try await Footage.shared.clip(), to: master)
        let camera = CameraRecorder.file(for: master)
        try FileManager.default.copyItem(at: try await Footage.shared.clip(), to: camera)
        try WebcamInfo(offset: 0.2).write(forCamera: camera)
        var savedURL: URL?
        let document = StudioDocument(store: StudioProjectStore(directory: base.appendingPathComponent("store")))
        document.load(recording: StudioRecording(files: [master, camera, WebcamInfo.file(forCamera: camera)], working: master, camera: camera, name: "Rec", folder: folder,
                                                 format: .mp4, gif: GIFOptions(), summary: "", warning: nil, onSaved: { url, _ in savedURL = url }))
        #expect(await waitUntil { document.isLoaded })
        #expect(document.hasWebcam && document.webcamSetup?.offset == 0.2 && !document.estimateIsExact)
        #expect(await waitUntil { document.player.currentItem?.videoComposition != nil && !document.isUpdating })

        document.setWebcamStyle(WebcamStyle(visible: false))
        #expect(await waitUntil { document.player.currentItem?.videoComposition == nil && !document.isUpdating })
        document.setWebcamStyle(WebcamStyle(corner: .topLeft, shape: .rounded))
        #expect(await waitUntil { document.player.currentItem?.videoComposition != nil && !document.isUpdating })

        document.saveRecording()
        #expect(await waitUntil { savedURL != nil })
        #expect(abs(try await AVURLAsset(url: try #require(savedURL)).load(.duration).seconds - 6) < 0.3)
        for file in [master, camera, WebcamInfo.file(forCamera: camera)] { #expect(!FileManager.default.fileExists(atPath: file.path)) }
    }

    @Test func aVideoWithoutACameraHasNoCameraControls() async throws {
        let document = try await openDocument()
        #expect(!document.hasWebcam)
        document.setWebcamStyle(WebcamStyle(visible: false))
        #expect(document.webcamStyle == WebcamStyle())
    }
}

@MainActor
struct StudioAnnotationDocumentTests {
    @Test func labelsAreAddedEditedRemovedKeptWithTheVideoAndShownInThePreview() async throws {
        let store = StudioProjectStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("studionotes-\(UUID().uuidString)"))
        let document = try await openDocument(store: store)
        document.seek(toSource: 1)
        document.addAnnotation(.text)
        document.addAnnotation(.box)
        #expect(document.annotations.count == 2 && document.hasEdits && !document.estimateIsExact)
        #expect(document.annotations[0].span == TimeSpan(1, 4))
        var edited = document.annotations[0]
        edited.text = "Look"; edited.x = 0.3
        document.updateAnnotation(edited)
        #expect(document.annotations[0].text == "Look")
        #expect(await waitUntil { document.player.currentItem?.videoComposition != nil && !document.isUpdating })

        document.close()
        let again = StudioDocument(store: store)
        again.load(url: try #require(document.sourceURL))
        #expect(await waitUntil { again.isLoaded })
        #expect(again.annotations == document.annotations)
        again.removeAnnotation(again.annotations[1].id)
        #expect(again.annotations.count == 1)
        again.resetAllEdits()
        #expect(again.annotations.isEmpty && !again.hasEdits)
    }
}
