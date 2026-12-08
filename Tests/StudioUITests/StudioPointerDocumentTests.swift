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

@MainActor
struct StudioCaptionDocumentTests {
    @Test func captionsFromAFileAreEditedDrawnSavedAsSRTAndKeptWithTheVideo() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("studiocap-\(UUID().uuidString)")
        let store = StudioProjectStore(directory: base)
        let document = try await openDocument(store: store)
        let file = base.appendingPathComponent("in.srt")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        try "1\n00:00:01,000 --> 00:00:03,000\nHello\n\n2\n00:00:04,000 --> 00:00:05,000\nWorld\n".write(to: file, atomically: true, encoding: .utf8)
        document.importSRT(from: file)
        #expect(document.captions.count == 2 && document.hasEdits && !document.estimateIsExact)
        #expect(await waitUntil { document.player.currentItem?.videoComposition != nil && !document.isUpdating })

        document.setCaptionText("Hello there", for: document.captions[0].id)
        let out = base.appendingPathComponent("out.srt")
        document.exportSRT(to: out)
        #expect(try String(contentsOf: out, encoding: .utf8).contains("Hello there"))

        document.setShowsCaptions(false)                                       // not drawn, but still there for the SRT
        #expect(document.captions.count == 2 && !document.hasEdits)
        #expect(await waitUntil { document.player.currentItem?.videoComposition == nil && !document.isUpdating })
        document.setShowsCaptions(true)
        document.close()
        let again = StudioDocument(store: store)
        again.load(url: try #require(document.sourceURL))
        #expect(await waitUntil { again.isLoaded })
        #expect(again.captions == document.captions)
        again.removeCaption(again.captions[0].id)
        #expect(again.captions.count == 1)
        again.resetAllEdits()
        #expect(again.captions.isEmpty)
        again.importSRT(from: base.appendingPathComponent("missing.srt"))
        #expect(again.captionMessage != nil)
    }
}

@MainActor
struct StudioAudioDocumentTests {
    @Test func musicAndLoudnessAreChosenKeptWithTheVideoAndReset() async throws {
        let tone = FileManager.default.temporaryDirectory.appendingPathComponent("tone-\(UUID().uuidString).wav")
        do {                                                  // closed before it is used, or it reads as empty
            let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 44_100, channels: 1, interleaved: false)!
            let file = try AVAudioFile(forWriting: tone, settings: format.settings)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100)!
            buffer.frameLength = buffer.frameCapacity
            try file.write(from: buffer)
        }
        let store = StudioProjectStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("studioaudio-\(UUID().uuidString)"))
        let document = try await openDocument(store: store)
        #expect(document.audio.isDefault && document.estimateIsExact)
        document.setMusic(tone); document.setMusicVolume(0.5); document.setOriginalVolume(0.8)
        #expect(document.audio == StudioAudio(musicPath: tone.path, musicVolume: 0.5, originalVolume: 0.8) && document.hasEdits && !document.estimateIsExact)
        #expect(await waitUntil { document.player.currentItem?.audioMix != nil && !document.isUpdating })
        document.close()
        let again = StudioDocument(store: store)
        again.load(url: try #require(document.sourceURL))
        #expect(await waitUntil { again.isLoaded })
        #expect(again.audio == document.audio)
        again.resetAllEdits()
        #expect(again.audio.isDefault && !again.hasEdits)
    }
}

@MainActor
struct StudioShuttleTests {
    @Test func jAndLPlayBackwardsAndForwardsAndFasterWithEachPressAndKStops() async throws {
        let document = try await openDocument()
        document.seek(toSource: 3)
        document.shuttle(forward: true);  #expect(document.playbackRate == 1)
        document.shuttle(forward: true);  #expect(document.playbackRate == 2)
        document.shuttle(forward: true);  #expect(document.playbackRate == 4)
        document.shuttle(forward: true);  #expect(document.playbackRate == 4)               // no faster than 4x
        document.shuttle(forward: false); #expect(document.playbackRate == 2)               // the other way slows down
        document.shuttle(forward: false); #expect(document.playbackRate == 1)
        document.shuttle(forward: false); #expect(!document.isPlaying)                      // and stops before turning round
        document.shuttle(forward: false); #expect(document.playbackRate == -1)
        document.shuttle(forward: false); #expect(document.playbackRate == -2)
        document.pause();                 #expect(document.playbackRate == 0)
        document.close()
    }
}

@MainActor
struct StudioTimelineViewModelTests {
    @Test func theTimelineZoomsAroundAMomentPansStaysInsideAndFitsAgain() async throws {
        let document = try await openDocument()
        #expect(document.timelineZoom == 1 && document.visibleSpan == TimeSpan(0, document.timeline.sourceDuration))
        document.zoomTimeline(by: 2, around: 3)
        #expect(document.timelineZoom == 2 && abs(document.visibleSpan.duration - document.timeline.sourceDuration / 2) < 0.001)
        #expect(document.visibleSpan.contains(3))
        let before = document.visibleSpan
        document.zoomTimeline(by: 100)
        #expect(document.timelineZoom == StudioDocument.maximumTimelineZoom && document.visibleSpan.duration < before.duration)
        document.panTimeline(to: -50); #expect(document.visibleSpan.start == 0)
        document.panTimeline(to: 500); #expect(abs(document.visibleSpan.end - document.timeline.sourceDuration) < 0.001)
        document.zoomTimeline(by: 0.001); #expect(document.timelineZoom == 1)
        document.zoomTimeline(by: 4); document.fitTimeline()
        #expect(document.timelineZoom == 1 && document.visibleSpan.start == 0)
        document.close()
    }

    @Test func aVideoWithSoundGetsAWaveformAndOneWithoutDoesNot() async throws {
        let plain = try await openDocument()
        try? await Task.sleep(nanoseconds: 800_000_000)
        #expect(plain.waveform.isEmpty)
        plain.close()

        let tone = FileManager.default.temporaryDirectory.appendingPathComponent("wf-\(UUID().uuidString).wav")
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 44_100, channels: 1, interleaved: false)!
        do {                                                                  // closed when this block ends, so the file is complete
            let file = try AVAudioFile(forWriting: tone, settings: format.settings)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100 * 3)!
            buffer.frameLength = buffer.frameCapacity
            for i in 0..<Int(buffer.frameLength) { buffer.floatChannelData![0][i] = 0.4 * sin(Float(i) * 0.06) }
            try file.write(from: buffer)
        }
        let withSound = FileManager.default.temporaryDirectory.appendingPathComponent("wf-\(UUID().uuidString).mp4")
        let source = try await Footage.shared.clip()
        try await StudioExporter.export(asset: AVURLAsset(url: source), sourceURL: source, timeline: EditTimeline(sourceDuration: 6), to: withSound, format: .mp4,
                                        quality: .original, audio: StudioAudio(musicPath: tone.path)) { _ in }
        let document = StudioDocument(store: StudioProjectStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("wf-store-\(UUID().uuidString)")))
        document.load(url: withSound)
        #expect(await waitUntil { document.isLoaded })
        #expect(await waitUntil { !document.waveform.isEmpty })
        #expect(document.waveform.count == 600 && document.waveform.max() == 1)
        document.close()
    }

    @Test func aHeldPictureIsAddedRemovedAndUndoneFromTheWindow() async throws {
        let document = try await openDocument()
        document.seek(toSource: 2)
        document.addFreeze()
        #expect(document.timeline.freezes.count == 1 && document.freezeAtPlayhead != nil && abs(document.editedDuration - 8) < 0.2)
        document.undo()
        #expect(document.timeline.freezes.isEmpty && document.freezeAtPlayhead == nil)
        document.redo()
        document.removeFreeze(try #require(document.freezeAtPlayhead).id)
        #expect(document.timeline.freezes.isEmpty && !document.hasEdits)
        document.close()
    }
}

@MainActor
struct StudioLiveMarksDocumentTests {
    @Test func markersAndZoomHereFlagsFromRecordingShowUpAsFlagsAndZooms() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("studiomarks-\(UUID().uuidString)")
        let folder = base.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let master = base.appendingPathComponent("master.mov")
        try FileManager.default.copyItem(at: try await Footage.shared.clip(), to: master)
        let pointerFile = PointerTrack.file(for: master)
        try PointerTrack(duration: 6, samples: [.init(time: 0, x: 0.5, y: 0.5)], clicks: [],
                         marks: [.init(time: 1.5, x: 0.4, y: 0.4, kind: .marker), .init(time: 3, x: 0.7, y: 0.3, kind: .zoom), .init(time: 4.5, x: 0.5, y: 0.5, kind: .marker)]).write(to: pointerFile)
        let document = StudioDocument(store: StudioProjectStore(directory: base.appendingPathComponent("store")))
        document.load(recording: StudioRecording(files: [master, pointerFile], working: master, pointer: pointerFile, name: "Rec", folder: folder, format: .mp4,
                                                 gif: GIFOptions(), summary: "", warning: nil, onSaved: { _, _ in }))
        #expect(await waitUntil { document.isLoaded })
        #expect(document.markers == [1.5, 4.5])
        #expect(document.zoomTrack.segments.count == 1 && document.zoomTrack.segments[0].x == 0.7 && document.hasEdits)
        document.seek(toSource: 0)
        document.jumpToMarker(forward: true); #expect(abs(document.playhead - 1.5) < 0.1)
        document.jumpToMarker(forward: true); #expect(abs(document.playhead - 4.5) < 0.1)
        document.jumpToMarker(forward: false); #expect(abs(document.playhead - 1.5) < 0.1)
        document.close()
    }
}
