import AVFoundation
import AppKit
import Foundation
import StudioEngine
import Testing
@testable import StudioUI

private func picture(at url: URL) throws {
    let context = CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
    let rep = NSBitmapImageRep(cgImage: context.makeImage()!)
    try rep.representation(using: .png, properties: [:])!.write(to: url)
}

@MainActor
struct StudioSequenceDocumentTests {
    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("studio-docseq-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test func addingAPictureMakesALongerVideoThatUndoesAndRedoes() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let document = try await openDocument()
        let png = folder.appendingPathComponent("card.png")
        try picture(at: png)
        let before = document.editedDuration
        document.add([png])
        #expect(await waitUntil { document.sequence.clips.count == 2 })
        #expect(abs(document.editedDuration - before - SequenceClip.pictureSeconds) < 0.05)
        #expect(document.timeline.clips.count == 2)
        #expect(!document.isCopied)
        #expect(await waitUntil { !document.isUpdating && abs((document.player.currentItem?.duration.seconds ?? 0) - document.editedDuration) < 0.1 })
        document.undo()
        #expect(document.sequence.clips.count == 1)
        #expect(abs(document.editedDuration - before) < 0.05)
        document.redo()
        #expect(document.sequence.clips.count == 2)
        document.close()
    }

    @Test func droppingNearTheStartPutsTheClipFirstAndEditsStayWithTheirClip() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let document = try await openDocument()
        document.seek(toSource: 1)
        document.addAnnotation(.text)
        let labelled = document.annotations[0].span
        let png = folder.appendingPathComponent("card.png")
        try picture(at: png)
        document.add([png], at: 0.2)
        #expect(await waitUntil { document.sequence.clips.count == 2 })
        #expect(document.sequence.clips[0].kind == .image)
        #expect(document.videoSize == DemoClip.size)                // the shape stays the opened video's
        #expect(abs(document.annotations[0].span.start - labelled.start - 5) < 0.001)
        // Move the video back in front of the picture: the label goes with it.
        document.movePiece(document.timeline.clips[1], to: 0)
        #expect(document.sequence.clips[0].kind == .video)
        #expect(document.selectedClip == document.timeline.clips[0])
        #expect(document.playhead == 0)
        #expect(document.videoSize == DemoClip.size)
        #expect(abs(document.annotations[0].span.start - labelled.start) < 0.001)
        document.close()
    }

    @Test func splitPiecesCanBeReorderedAndRemoved() async throws {
        let document = try await openDocument()
        document.seek(toSource: 2)
        document.split()
        #expect(document.timeline.clips.count == 2)
        let second = document.timeline.clips[1]
        document.movePiece(second, to: 0)
        #expect(document.sequence.clips.count == 2)
        #expect(document.sequence.clips[0].start == 2)
        #expect(abs(document.editedDuration - 6) < 0.05)
        document.removeClip(document.sequence.clips[0].id)
        #expect(abs(document.editedDuration - 2) < 0.05)
        document.removeClip(document.sequence.clips[0].id)          // the last one stays
        #expect(document.sequence.clips.count == 1)
        document.close()
    }

    @Test func theClipsComeBackWhenTheVideoIsOpenedAgain() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = StudioProjectStore(directory: folder.appendingPathComponent("store"))
        let png = folder.appendingPathComponent("card.png")
        try picture(at: png)
        let first = try await openDocument(store: store)
        first.add([png], at: 0)
        #expect(await waitUntil { first.sequence.clips.count == 2 })
        first.close()
        let again = try await openDocument(store: store)
        #expect(again.sequence.clips.map(\.kind) == [.image, .video])
        #expect(abs(again.editedDuration - first.editedDuration) < 0.05)
        #expect(again.missingClips.isEmpty)
        try FileManager.default.removeItem(at: png)
        #expect(again.missingClips.count == 1)
        let moved = folder.appendingPathComponent("moved.png")
        try picture(at: moved)
        again.relink(png.standardizedFileURL.path, to: moved)
        #expect(again.missingClips.isEmpty)
        again.close()
    }

    @Test func soundFollowsItsClipWhenOnlyOneClipHasIt() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        // A clip with sound after a silent one.
        let silent = folder.appendingPathComponent("silent.mp4")
        try await DemoClip.generate(to: silent, seconds: 2)
        let noisy = folder.appendingPathComponent("noisy.mov")
        let composition = AVMutableComposition()
        let video = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!
        let sound = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)!
        let wave = folder.appendingPathComponent("tone.wav")
        try Self.tone(seconds: 2, to: wave)
        let range = CMTimeRange(start: .zero, duration: CMTime(seconds: 2, preferredTimescale: 600))
        try await video.insertTimeRange(range, of: AVURLAsset(url: silent).loadTracks(withMediaType: .video)[0], at: .zero)
        try await sound.insertTimeRange(range, of: AVURLAsset(url: wave).loadTracks(withMediaType: .audio)[0], at: .zero)
        let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality)!
        session.outputURL = noisy
        session.outputFileType = .mov
        await session.export()

        let document = try await openDocument()
        let length = document.editedDuration
        document.add([noisy])
        #expect(await waitUntil { document.sequence.clips.count == 2 && document.readTracks.contains(0) })
        let bars = document.trackWaveforms[0]
        #expect(bars.prefix(bars.count / 2).allSatisfy { $0 == 0 })
        #expect(bars.suffix(50).contains { $0 > 0.2 })
        let out = folder.appendingPathComponent("out.mp4")
        document.export(to: out)
        #expect(await waitUntil { if case .done = document.exportState { true } else { false } })
        let asset = AVURLAsset(url: out)
        #expect(abs(try await asset.load(.duration).seconds - (length + 2)) < 0.15)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        #expect(audio.count == 1)
        document.close()
    }

    private static func tone(seconds: Double, to url: URL) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
        let frames = AVAudioFrameCount(seconds * 44_100)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        for index in 0..<Int(frames) { buffer.floatChannelData![0][index] = 0.5 * sin(Float(index) * 2 * .pi * 440 / 44_100) }
        try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
    }
}

@MainActor
struct StudioHistoryTests {
    @Test func undoHasNoLimitAndTheHistoryCanBeJumpedThrough() async throws {
        let document = try await openDocument()
        for index in 0..<260 { document.setZoomScaleForTest(index) }
        #expect(document.historyNames.count == 260)
        #expect(document.historyPosition == 260)
        document.jumpHistory(to: 0)
        #expect(document.annotations.isEmpty)
        #expect(document.historyPosition == 0)
        #expect(document.historyNames.count == 260)
        document.jumpHistory(to: 260)
        #expect(document.annotations.count == 260)
        document.jumpHistory(to: 10)
        #expect(document.annotations.count == 10)
        // A new change drops what was undone.
        document.split()
        #expect(!document.canRedo)
        document.close()
    }

    @Test func aDragIsOneStepHoweverManyChangesItMakes() async throws {
        let document = try await openDocument()
        document.addAnnotation(.text)
        let steps = document.historyPosition
        var item = document.annotations[0]
        document.beginGesture()
        for step in 1...30 { item.x = Double(step) / 40; document.updateAnnotation(item) }
        document.endGesture()
        #expect(document.historyPosition == steps + 1)
        document.undo()
        #expect(document.annotations[0].x == 0.5)
        document.redo()
        #expect(document.annotations[0].x == 0.75)
        // A drag that ends where it began is no step at all.
        document.beginGesture()
        item.x = 0.1; document.updateAnnotation(item)
        item.x = 0.75; document.updateAnnotation(item)
        document.endGesture()
        #expect(document.historyPosition == steps + 1)
        document.close()
    }
}

private extension StudioDocument {
    func setZoomScaleForTest(_ index: Int) { addAnnotation(.box) }
}

@MainActor
struct StudioHistoryMemoryTests {
    private func footprint() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
        return Double(info.phys_footprint) / 1_048_576
    }

    @Test func twoThousandStepsOfUndoStayCheap() async throws {
        let document = try await openDocument()
        for _ in 0..<20 { document.addAnnotation(.box) }
        let before = footprint()
        for index in 0..<1000 {
            document.setShowsCaptions(index % 2 == 1)
            document.setOriginalVolume(index % 2 == 0 ? 0.5 : 0.8)
        }
        let grown = footprint() - before
        print("history: \(document.historyPosition) steps, +\(String(format: "%.1f", grown)) MB")
        #expect(document.historyPosition > 2000)
        #expect(grown < 60)
        document.close()
    }
}
