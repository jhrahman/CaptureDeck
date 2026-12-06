import AVFoundation
import CoreGraphics
import CoreModels
import Foundation
import ImageIO
import Platform
import RecordingEngine
import RecordingUI
import StudioEngine
import Testing
@testable import Cloud
@testable import StudioUI

/// The recording path from the real screen to a trimmed, edited, exported and uploaded video. The screen is recorded for real
/// (system sound on, microphone off, because that would need its own permission prompt), then everything after is the app's own code.
@Suite(.serialized, .enabled(if: Screen.captureIsPossible, Screen.needsScreen)) struct RecordingPipelineE2ETests {
    private func configuration(audio: Bool = true) -> RecordingConfiguration {
        var configuration = RecordingConfiguration()
        configuration.frameRate = .fps30
        configuration.codec = .hevc
        configuration.quality = .balanced
        configuration.capturesSystemAudio = audio
        configuration.capturesMicrophone = false
        return configuration
    }

    /// Records `source` for `seconds` and returns the finished file and what the recorder reports.
    private func record(_ source: RecordingSource, seconds: Double, audio: Bool = true, pauseFor: Double = 0) async throws -> (URL, RecordingStats, CaptureGeometry) {
        try Screen.requireAccess()
        let url = tempURL("mov", "rec")
        let recorder = ScreenRecorder(source: source, configuration: configuration(audio: audio))
        try await recorder.start(writingTo: url)
        let geometry = recorder.geometry
        if pauseFor > 0 {
            try await Task.sleep(nanoseconds: UInt64(seconds / 2 * 1_000_000_000))
            recorder.pause()
            try await Task.sleep(nanoseconds: UInt64(pauseFor * 1_000_000_000))
            recorder.resume()
            try await Task.sleep(nanoseconds: UInt64(seconds / 2 * 1_000_000_000))
        } else {
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        }
        let stats = try await recorder.stop()
        return (url, stats, geometry)
    }

    private func facts(_ url: URL) async throws -> (duration: Double, size: CGSize, video: Int, audio: Int, playable: Bool) {
        let asset = AVURLAsset(url: url)
        let video = try await asset.loadTracks(withMediaType: .video)
        let size = try await video.first?.load(.naturalSize) ?? .zero
        return (try await asset.load(.duration).seconds, size, video.count, try await asset.loadTracks(withMediaType: .audio).count, try await asset.load(.isPlayable))
    }

    private func frame(_ url: URL, at seconds: Double) async throws -> CGImage {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.3, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.3, preferredTimescale: 600)
        return try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
    }

    // MARK: Recording

    @Test func aDisplayRecordingIsAPlayableMovieOfTheRightSizeAndLength() async throws {
        let (url, stats, geometry) = try await record(.display(Screen.main), seconds: 3)
        defer { try? FileManager.default.removeItem(at: url) }
        let f = try await facts(url)
        #expect(f.playable && f.video == 1)
        #expect(abs(f.duration - 3) < 0.8, "recorded \(f.duration) s for a 3 s recording")
        #expect(f.size == CGSize(width: geometry.width, height: geometry.height) && f.size.width >= Screen.pixelSize.width / 2, "movie \(f.size), geometry \(geometry.width)x\(geometry.height)")
        #expect(stats.framesWritten > 0 && stats.duration > 2, "stats \(stats)")
        #expect(stats.framesDropped == 0, "the encoder dropped \(stats.framesDropped) frames")
        #expect(colorVariety(try await frame(url, at: 1)) > 8, "the recorded picture looks blank")
        #expect(f.audio == 1, "system sound was asked for, so the movie must carry a sound track (silent or not); found \(f.audio)")
    }

    @Test func aRecordingWithoutSoundHasNoSoundTrack() async throws {
        let (url, _, _) = try await record(.display(Screen.main), seconds: 2, audio: false)
        defer { try? FileManager.default.removeItem(at: url) }
        let f = try await facts(url)
        #expect(f.playable && f.audio == 0)
    }

    @Test func aRegionRecordingIsExactlyTheRegionSize() async throws {
        let rect = CGRect(x: 0, y: 0, width: 640, height: 360)
        let (url, _, geometry) = try await record(.region(rect, display: Screen.main), seconds: 2, audio: false)
        defer { try? FileManager.default.removeItem(at: url) }
        let f = try await facts(url)
        #expect(f.playable && Int(f.size.width) == geometry.width && Int(f.size.height) == geometry.height)
        #expect(f.size.width / f.size.height > 1.7 && f.size.width / f.size.height < 1.85, "16:9 region came out \(f.size)")
    }

    @Test func aWindowRecordingFollowsOneWindow() async throws {
        try Screen.requireAccess()
        guard let window = await Screen.someOtherWindow() else { Issue.record("no suitable window is open to record; open any app window and rerun"); return }
        let (url, stats, _) = try await record(.window(window.windowID), seconds: 2, audio: false)
        defer { try? FileManager.default.removeItem(at: url) }
        let f = try await facts(url)
        #expect(f.playable && f.size.width > 100 && stats.framesWritten > 0)
    }

    @Test func pausingLeavesOutThePausedTimeAndKeepsPlaying() async throws {
        let (url, _, _) = try await record(.display(Screen.main), seconds: 3, audio: false, pauseFor: 2)
        defer { try? FileManager.default.removeItem(at: url) }
        let f = try await facts(url)
        #expect(f.playable)
        #expect(abs(f.duration - 3) < 0.9, "3 s recorded plus 2 s paused should be about 3 s long, was \(f.duration)")
    }

    @Test func theMousePointerIsRecordedApartFromThePictureAndSurvivesToTheFile() async throws {
        try Screen.requireAccess()
        var settings = configuration(audio: false)
        settings.recordsPointerData = true
        let url = tempURL("mov", "ptr")
        let recorder = ScreenRecorder(source: .display(Screen.main), configuration: settings)
        try await recorder.start(writingTo: url)
        let home = CGEvent(source: nil)?.location ?? .zero
        let bounds = CGDisplayBounds(Screen.main)
        for step in 0..<12 {                                          // the real pointer moves across the screen
            CGWarpMouseCursorPosition(CGPoint(x: bounds.midX + CGFloat(step) * 12, y: bounds.midY + CGFloat(step) * 6))
            try await Task.sleep(nanoseconds: 120_000_000)
        }
        let stats = try await recorder.stop()
        CGWarpMouseCursorPosition(home)
        defer { try? FileManager.default.removeItem(at: url) }
        let track = try #require(recorder.pointerTrack)
        #expect(track.samples.count >= 6, "the pointer's path was kept: \(track.samples.count) readings")
        #expect(abs(track.duration - stats.duration) < 0.01 && track.samples.allSatisfy { $0.time <= stats.duration + 0.5 })
        let middle = try #require(track.position(at: 0.8))
        #expect(middle.x > 0.3 && middle.x < 0.8 && middle.y > 0.3 && middle.y < 0.8, "near the middle of the screen, got \(middle)")
        let file = tempURL("json", "ptr")
        defer { try? FileManager.default.removeItem(at: file) }
        try track.write(to: file)
        #expect(PointerTrack.read(from: file) == track)
    }

    /// A real camera and permission to use it for the test runner (the permission cannot be asked for in a test).
    static var cameraIsUsable: Bool { !Camera.available().isEmpty && AVCaptureDevice.authorizationStatus(for: .video) == .authorized }

    @Test(.enabled(if: RecordingPipelineE2ETests.cameraIsUsable)) func theCameraIsRecordedAsItsOwnFileLinedUpWithTheScreen() async throws {
        try Screen.requireAccess()
        var settings = configuration(audio: false)
        settings.recordsCamera = true
        let url = tempURL("mov", "cam")
        let recorder = ScreenRecorder(source: .display(Screen.main), configuration: settings)
        try await recorder.start(writingTo: url)
        try await Task.sleep(nanoseconds: 2_500_000_000)
        recorder.pause()
        try await Task.sleep(nanoseconds: 1_000_000_000)
        recorder.resume()
        try await Task.sleep(nanoseconds: 1_000_000_000)
        let stats = try await recorder.stop()
        defer { try? FileManager.default.removeItem(at: url) }
        let camera = try #require(recorder.cameraFile)
        defer { try? FileManager.default.removeItem(at: camera.url) }
        let length = try await AVURLAsset(url: camera.url).load(.duration).seconds
        #expect(camera.offset > -0.5 && camera.offset < 3, "the camera started at about the same time as the screen: \(camera.offset)")
        #expect(abs(length - stats.duration) < 1.0, "the pause is left out of the camera too: camera \(length) s, screen \(stats.duration) s")
    }

    @Test func aMovieStillBeingRecordedIsAlreadyPlayableSoACrashLosesLittle() async throws {
        try Screen.requireAccess()
        let url = tempURL("mov", "live")
        let copy = tempURL("mov", "copy")
        defer { try? FileManager.default.removeItem(at: url); try? FileManager.default.removeItem(at: copy) }
        let recorder = ScreenRecorder(source: .display(Screen.main), configuration: configuration(audio: false))
        try await recorder.start(writingTo: url)
        try await Task.sleep(nanoseconds: 9_000_000_000)
        try FileManager.default.copyItem(at: url, to: copy)          // what a crash would leave behind
        _ = try await recorder.stop()
        let f = try await facts(copy)
        #expect(f.playable && f.video == 1, "the half-written movie cannot be played")
        #expect(f.duration > 3, "only \(f.duration) s survived; fragments are written every 4 s")
    }

    // MARK: Review: trim and export

    private func reviewModel(for master: URL, workFolder: URL, format: ExportFormat) async throws -> ReviewModel {
        let duration = try await AVURLAsset(url: master).load(.duration).seconds
        return await ReviewModel(master: master, duration: duration, summary: "E2E", warning: nil, name: "E2E recording", format: format,
                                 formats: ExportFormat.allCases, gifOptions: GIFOptions(frameRate: 8, maximumWidth: 320), mixesAudio: false,
                                 audioBitrate: 128_000, workFolder: workFolder, exactTrim: true)
    }

    @Test func savingWithoutAWindowTrimsExactlyAndSavesInEveryFormat() async throws {
        let (recorded, _, _) = try await record(.display(Screen.main), seconds: 4, audio: false)
        defer { try? FileManager.default.removeItem(at: recorded) }
        for format in ExportFormat.allCases {
            // The model moves or deletes its master when saving, so each format gets its own copy.
            let master = tempURL("mov", "master"), work = FileManager.default.temporaryDirectory.appendingPathComponent("e2e-work-\(UUID().uuidString)")
            try FileManager.default.copyItem(at: recorded, to: master)
            let destination = tempURL(format.fileExtension, "saved")
            defer { try? FileManager.default.removeItem(at: destination); try? FileManager.default.removeItem(at: master); try? FileManager.default.removeItem(at: work) }
            let model = try await reviewModel(for: master, workFolder: work, format: format)
            await model.waitUntilPrepared()
            await model.setTrim(start: 1.0, end: 3.0)
            await model.waitUntilPrepared()
            let bytes: Int64 = await MainActor.run { if case .ready(let b) = model.size { b } else { -1 } }
            #expect(bytes > 1_000, "\(format): the size shown before saving should be the real file's (got \(bytes))")
            try await MainActor.run { try model.save(to: destination) }
            #expect(FileSizeText.size(of: destination) == bytes, "\(format): the saved file is not the one whose size was shown")
            if format == .gif {
                let file = try #require(CGImageSourceCreateWithURL(destination as CFURL, nil))
                #expect(CGImageSourceGetCount(file) >= 12 && CGImageSourceGetCount(file) <= 20, "a 2 s GIF at 8 fps is about 16 frames, got \(CGImageSourceGetCount(file))")
            } else {
                let f = try await facts(destination)
                #expect(f.playable && abs(f.duration - 2) < 0.35, "\(format): trimmed to 2 s but is \(f.duration) s")
            }
        }
    }

    @Test func discardingARecordingRemovesEveryTemporaryFile() async throws {
        let (recorded, _, _) = try await record(.display(Screen.main), seconds: 2, audio: false)
        let master = tempURL("mov", "master"), work = FileManager.default.temporaryDirectory.appendingPathComponent("e2e-work-\(UUID().uuidString)")
        try FileManager.default.moveItem(at: recorded, to: master)
        let model = try await reviewModel(for: master, workFolder: work, format: .mp4)
        await model.waitUntilPrepared()
        await MainActor.run { model.discard() }
        #expect(!FileManager.default.fileExists(atPath: master.path) && !FileManager.default.fileExists(atPath: work.path))
    }

    // MARK: Studio and upload

    @Test func aRecordingOpensInStudioIsEditedAndExportsToTheEditedLength() async throws {
        let (recorded, _, _) = try await record(.display(Screen.main), seconds: 4, audio: false)
        defer { try? FileManager.default.removeItem(at: recorded) }
        let out = tempURL("mp4", "studio-out")
        defer { try? FileManager.default.removeItem(at: out) }
        let store = StudioProjectStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("e2e-studio-\(UUID().uuidString)"))
        try await Task { @MainActor in
            let document = StudioDocument(store: store)
            document.load(url: recorded)
            for _ in 0..<600 where !document.isLoaded { try await Task.sleep(nanoseconds: 50_000_000) }
            try #require(document.isLoaded, "Studio did not open the recording")
            document.seek(toSource: 1); document.split(); document.seek(toSource: 2); document.split()
            document.selectedClip = document.timeline.clip(at: 1.5); document.deleteSelection()       // 1 s out
            document.selectedClip = document.timeline.clip(at: 3.2); document.setSpeed(2)               // last second plays twice as fast
            document.exportFormat = .mp4
            document.export(to: out)
            for _ in 0..<1200 { if case .working = document.exportState { try await Task.sleep(nanoseconds: 50_000_000) } else { break } }
            guard case .done = document.exportState else { Issue.record("export ended as \(document.exportState)"); return }
            document.close()
        }.value
        let f = try await facts(out)
        // Clips were [0,1] [1,2] [2,end]: the middle one is cut and the last plays at 2x, so the result is 1 s + (length - 2 s) / 2.
        let recordedLength = try await facts(recorded).duration
        let expected = 1.0 + (recordedLength - 2.0) / 2.0
        #expect(f.playable && abs(f.duration - expected) < 0.4, "recording was \(recordedLength) s; expected about \(expected) s, got \(f.duration) s")
    }

    @Test func aFreshRecordingTrimsAndSavesFromStudioThenLeavesNothingBehind() async throws {
        let (recorded, _, _) = try await record(.display(Screen.main), seconds: 4, audio: false)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("e2e-save-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: recorded); try? FileManager.default.removeItem(at: folder) }
        let store = StudioProjectStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("e2e-studio-\(UUID().uuidString)"))
        let recordedLength = try await facts(recorded).duration
        let result = try await Task { @MainActor () -> (URL?, Int) in
            var savedURL: URL?
            var closed = 0
            let document = StudioDocument(store: store)
            document.closeWindow = { closed += 1 }
            document.load(recording: StudioRecording(files: [recorded], working: recorded, name: "E2E recording", folder: folder, format: .mp4, gif: GIFOptions(),
                                                     summary: "", warning: nil, onSaved: { url, _ in savedURL = url }))
            for _ in 0..<600 where !document.isLoaded { try await Task.sleep(nanoseconds: 50_000_000) }
            try #require(document.isLoaded, "Studio did not open the recording")
            document.setTrim(start: 1)                                   // drop the first second
            document.saveRecording()
            for _ in 0..<1200 where savedURL == nil { try await Task.sleep(nanoseconds: 50_000_000) }
            document.close()
            return (savedURL, closed)
        }.value
        let url = try #require(result.0, "the recording was not saved")
        #expect(url.deletingLastPathComponent().path == folder.path && url.lastPathComponent == "E2E recording.mp4" && result.1 == 1, "saved to \(url.path), folder \(folder.path), closed \(result.1)")
        // A still screen stores few frames: the saved file must still start at its first frame, not run long behind a late first frame.
        let track = try #require(try await AVURLAsset(url: url).loadTracks(withMediaType: .video).first)
        let segments = try await track.load(.segments)
        #expect(segments.count == 1 && segments[0].timeMapping.source.start.seconds < 0.05, "the video starts late: \(segments.map { $0.timeMapping.source.start.seconds })")
        let f = try await facts(url)
        #expect(f.playable && abs(f.duration - (recordedLength - 1)) < 0.4, "recording was \(recordedLength) s, saved file is \(f.duration) s")
        #expect(!FileManager.default.fileExists(atPath: recorded.path), "the recording should be deleted once saved")
    }

    @Test func aFinishedRecordingUploadsAsAStreamedFileAndTheServerHashMatches() async throws {
        let (recorded, _, _) = try await record(.display(Screen.main), seconds: 3, audio: false)
        defer { try? FileManager.default.removeItem(at: recorded) }
        let server = LoopbackS3Server(accessKey: "AKREC", secretKey: "recSECRET")
        let port = try await server.start()
        defer { server.stop() }
        let provider = S3Provider(config: S3Config(endpoint: "http://127.0.0.1:\(port)", region: "us-east-1", bucket: "videos", accessKey: "AKREC", secretKey: "recSECRET"))
        let name = CloudUploader.objectName(template: "{yyyy}/{MM}/{kind}-{random}", date: Date(), context: NamingContext(kind: "recording"), fileExtension: "mov")
        let link = try await provider.upload(.file(recorded), name: name, contentType: "video/quicktime", progress: nil)
        let request = try #require(server.received.last)
        #expect(request.signatureValid && request.hashHeaderMatchesBody)
        #expect(request.bodyBytes == Int(FileSizeText.size(of: recorded)))
        #expect(request.bodyHash == (try SigV4.sha256Hex(file: recorded)))
        #expect(link.url.lastPathComponent.hasPrefix("recording-") && link.url.pathExtension == "mov")
    }
}
