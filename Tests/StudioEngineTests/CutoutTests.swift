import AVFoundation
import CoreImage
import Foundation
import RecordingEngine
import os
import Testing
@testable import StudioEngine

/// A real photograph that ships with macOS, as a short video: a clear subject on its own background.
private func parrot(in folder: URL, seconds: Double) async throws -> URL {
    let still = AVURLAsset(url: try await StillClip.video(for: URL(fileURLWithPath: "/Library/User Pictures/Animals/Parrot.heic")))
    let composition = AVMutableComposition()
    let target = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!
    let source = try await still.loadTracks(withMediaType: .video)[0]
    for index in 0..<Int(seconds) {
        try target.insertTimeRange(CMTimeRange(start: .zero, duration: CMTime(value: 1, timescale: 1)), of: source, at: CMTime(value: CMTimeValue(index), timescale: 1))
    }
    let url = folder.appendingPathComponent("parrot.mov")
    let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality)!
    session.outputURL = url; session.outputFileType = .mov
    await session.export()
    return url
}

private var havePicture: Bool { FileManager.default.fileExists(atPath: "/Library/User Pictures/Animals/Parrot.heic") }

struct CutoutTests {
    private func sequence(_ url: URL, seconds: Double, _ change: (inout Cutout) -> Void) -> StudioSequence {
        var cutout = Cutout(); change(&cutout)
        var look = ClipLook(); look.cutout = cutout
        return StudioSequence(clips: [SequenceClip(path: url.path, duration: seconds)], looks: [LookSegment(span: TimeSpan(0, seconds), look: look)])
    }

    private func export(_ url: URL, _ sequence: StudioSequence, to out: URL, format: ExportFormat = .mp4, seconds: Double = 1) async throws {
        try await StudioExporter.export(asset: AVURLAsset(url: url), sourceURL: url, timeline: EditTimeline(sourceDuration: seconds), to: out, format: format,
                                        quality: .original, sequence: sequence) { _ in }
    }

    @Test func withNoPersonInTheFrameTheWholePictureIsReplaced() async throws {
        let folder = try TestMedia.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let red = try await TestMedia.video((1, 0, 0), width: 320, height: 240, seconds: 1, in: folder)
        let out = folder.appendingPathComponent("out.mp4")
        try await export(red, sequence(red, seconds: 1) { $0.color = TextColor(0, 1, 0) }, to: out)
        let c = try await TestMedia.color(of: out, at: 0.5)
        #expect(c.g > 200 && c.r < 70, "\(c)")
    }

    @Test(.enabled(if: havePicture && Cutout.anythingIsAvailable)) func theAnySubjectPassKeepsTheSubjectAndRemovesTheRest() async throws {
        let folder = try TestMedia.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let video = try await parrot(in: folder, seconds: 1)
        let mask = folder.appendingPathComponent("mask.mp4")
        let seen = OSAllocatedUnfairLock(initialState: 0.0)
        try await SubjectMaskPass.make(from: video, to: mask) { value in seen.withLock { $0 = max($0, value) } }
        #expect(seen.withLock { $0 } == 1)
        #expect(abs(try await AVURLAsset(url: mask).load(.duration).seconds - 1) < 0.1)
        let size = try await AVURLAsset(url: mask).loadTracks(withMediaType: .video)[0].load(.naturalSize)
        #expect(max(size.width, size.height) <= SubjectMaskPass.longestSide)
        // The mask is white somewhere in the middle and black in a corner.
        let middle = try await TestMedia.color(of: mask, at: 0.5), corner = try await TestMedia.color(of: mask, at: 0.5, x: 0.03, y: 0.03)
        #expect(middle.g > 180 && corner.g < 60, "\(middle) \(corner)")

        var scene = sequence(video, seconds: 1) { $0.subject = .anything; $0.color = TextColor(0, 0, 1); $0.feather = 0 }
        scene.masks = [video.path: mask.path]
        let out = folder.appendingPathComponent("out.mp4")
        try await export(video, scene, to: out)
        let kept = try await TestMedia.color(of: out, at: 0.5), original = try await TestMedia.color(of: video, at: 0.5)
        let removed = try await TestMedia.color(of: out, at: 0.5, x: 0.03, y: 0.03)
        #expect(abs(kept.r - original.r) < 25 && abs(kept.g - original.g) < 25, "\(kept) against \(original)")
        #expect(removed.b > 200 && removed.r < 60, "\(removed)")
    }

    @Test(.enabled(if: havePicture && Cutout.anythingIsAvailable)) func aTransparentExportCarriesAlpha() async throws {
        let folder = try TestMedia.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let video = try await parrot(in: folder, seconds: 1)
        let mask = folder.appendingPathComponent("mask.mp4")
        try await SubjectMaskPass.make(from: video, to: mask) { _ in }
        var scene = sequence(video, seconds: 1) { $0.subject = .anything; $0.behind = .transparent }
        scene.masks = [video.path: mask.path]
        let out = folder.appendingPathComponent("out.mov")
        try await export(video, scene, to: out, format: .mov)
        let track = try await AVURLAsset(url: out).loadTracks(withMediaType: .video)[0]
        let formats = try await track.load(.formatDescriptions)
        #expect(CMFormatDescriptionGetExtension(formats[0], extensionKey: kCMFormatDescriptionExtension_ContainsAlphaChannel) as? Bool == true)
        let reader = try AVAssetReader(asset: AVURLAsset(url: out))
        let output = AVAssetReaderTrackOutput(track: try await reader.asset.loadTracks(withMediaType: .video)[0], outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(output); reader.startReading()
        let buffer = CMSampleBufferGetImageBuffer(try #require(output.copyNextSampleBuffer()))!
        CVPixelBufferLockBaseAddress(buffer, .readOnly); defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        let row = CVPixelBufferGetBytesPerRow(buffer), w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        #expect(base[10 * row + 10 * 4 + 3] < 30, "the corner is not see-through")
        #expect(base[(h / 2) * row + (w / 2) * 4 + 3] > 225, "the subject is not solid")
    }

    @Test(.enabled(if: havePicture && Cutout.anythingIsAvailable)) func thePassStopsWhenCancelledAndLeavesNoFile() async throws {
        let folder = try TestMedia.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let video = try await parrot(in: folder, seconds: 6)
        let mask = folder.appendingPathComponent("mask.mp4")
        let started = OSAllocatedUnfairLock(initialState: false)
        let task = Task { try await SubjectMaskPass.make(from: video, to: mask) { _ in started.withLock { $0 = true } } }
        while !started.withLock({ $0 }) { try await Task.sleep(nanoseconds: 10_000_000) }
        let at = Date()
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(Date().timeIntervalSince(at) < 1)
        #expect(!FileManager.default.fileExists(atPath: mask.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".mp4") }.isEmpty)
    }

    @Test(.enabled(if: havePicture)) func findingPeopleIsQuickEnoughForPreview() async throws {
        let folder = try TestMedia.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 1920, 1080, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        let masker = PersonMasker(accurate: false)
        _ = masker.mask(for: buffer!, key: 0)
        let start = Date()
        for key in 1...20 { _ = masker.mask(for: buffer!, key: key) }
        let each = Date().timeIntervalSince(start) / 20 * 1000
        print("people mask at 1080p: \(String(format: "%.1f", each)) ms a frame")
        #expect(each < 40)
    }

    @Test func theChoiceIsSavedAndOldLooksStillLoad() throws {
        var look = ClipLook(); look.cutout = Cutout(); look.cutout?.behind = .blur
        #expect(try JSONDecoder().decode(ClipLook.self, from: JSONEncoder().encode(look)) == look)
        #expect(try JSONDecoder().decode(ClipLook.self, from: Data("{}".utf8)).cutout == nil)
        #expect(!look.isPlain)
    }
}
