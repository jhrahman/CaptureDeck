import AVFoundation
import Foundation
import RecordingEngine
import StudioEngine
import Testing
@testable import StudioUI

/// The demo video with a tone as its sound, so the sound controls have something to act on.
@MainActor
private func openWithSound() async throws -> (StudioDocument, URL) {
    let tone = FileManager.default.temporaryDirectory.appendingPathComponent("sound-\(UUID().uuidString).wav")
    do {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 44_100, channels: 1, interleaved: false)!
        let file = try AVAudioFile(forWriting: tone, settings: format.settings)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100 * 6)!
        buffer.frameLength = buffer.frameCapacity
        for i in 0..<Int(buffer.frameLength) { buffer.floatChannelData![0][i] = 0.4 * sin(Float(i) * 0.06) }
        try file.write(from: buffer)
    }
    let source = try await Footage.shared.clip()
    let withSound = FileManager.default.temporaryDirectory.appendingPathComponent("withsound-\(UUID().uuidString).mp4")
    try await StudioExporter.export(asset: AVURLAsset(url: source), sourceURL: source, timeline: EditTimeline(sourceDuration: 6), to: withSound, format: .mp4,
                                    quality: .original, audio: StudioAudio(musicPath: tone.path)) { _ in }
    let document = StudioDocument(store: StudioProjectStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("sound-store-\(UUID().uuidString)")))
    document.load(url: withSound)
    #expect(await waitUntil { document.isLoaded })
    return (document, tone)
}

@MainActor
struct StudioTwoTrackRecordingTests {
    /// A recording with the Mac's sound and a microphone: both can be adjusted, and saving puts them into one track only if the setting asks.
    @Test(arguments: [true, false]) func aRecordingKeepsItsTwoSoundsApartInStudioAndSavesAsTheSettingSays(mixes: Bool) async throws {
        let (first, _) = try await openWithSound()
        let withSound = try #require(first.sourceURL)
        first.close()
        // The same video and sound, with the sound on two tracks.
        let asset = AVURLAsset(url: withSound)
        let whole = CMTimeRange(start: .zero, duration: try await asset.load(.duration))
        let composition = AVMutableComposition()
        try composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)?.insertTimeRange(whole, of: try await asset.loadTracks(withMediaType: .video)[0], at: .zero)
        let sound = try await asset.loadTracks(withMediaType: .audio)[0]
        for _ in 0..<2 { try composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)?.insertTimeRange(whole, of: sound, at: .zero) }
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("tworec-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let master = base.appendingPathComponent("master.mov")
        let session = try #require(AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough))
        session.outputURL = master; session.outputFileType = .mov
        await session.export()
        try #require(session.status == .completed)
        let folder = base.appendingPathComponent("saved")
        var saved: URL?
        let document = StudioDocument(store: StudioProjectStore(directory: base.appendingPathComponent("store")))
        document.load(recording: StudioRecording(files: [master], working: master, name: "Two", folder: folder, format: .mp4, gif: GIFOptions(),
                                                 summary: "", warning: nil, mixesAudio: mixes, onSaved: { url, _ in saved = url }))
        #expect(await waitUntil { document.isLoaded })
        #expect(document.soundTrackCount == 2 && document.trackName(0) == "Mac sound" && document.trackName(1) == "Microphone")
        #expect(document.isCopied && document.estimateIsExact == !mixes)
        document.saveRecording()
        #expect(await waitUntil { saved != nil })
        let tracks = try await AVURLAsset(url: try #require(saved)).loadTracks(withMediaType: .audio).count
        #expect(tracks == (mixes ? 1 : 2))
        try? FileManager.default.removeItem(at: base)
    }
}

@MainActor
struct StudioSoundDocumentTests {
    @Test func aLoudnessChangeSwapsTheMixWithoutReloadingTheVideo() async throws {
        let (document, _) = try await openWithSound()
        #expect(document.soundTrackCount == 1 && document.trackName(0) == "Sound")
        #expect(await waitUntil { !document.isUpdating && document.player.currentItem != nil })
        let item = document.player.currentItem
        document.setTrackMuted(true, track: 0)
        #expect(document.notice?.text == "Sound muted." && document.audio.mix(ofTrack: 0).muted)
        #expect(await waitUntil { document.player.currentItem?.audioMix != nil })
        #expect(document.player.currentItem === item, "the picture must not reload for a volume change")
        document.undo()
        #expect(!document.audio.mix(ofTrack: 0).muted)
        #expect(await waitUntil { document.player.currentItem?.audioMix == nil })
        document.close()
    }

    @Test func oneClipCanBeMutedWithTheMKeysActionAndUndone() async throws {
        let (document, _) = try await openWithSound()
        document.seek(toSource: 3); document.split()
        document.selectedClip = document.timeline.clip(at: 4); document.selectedTrack = 0
        document.toggleClipMute()
        #expect(document.isActiveClipMuted && document.audio.sections == [VolumeSection(track: 0, span: TimeSpan(3, 6), volume: 0)])
        #expect(document.notice?.text.contains("muted") == true)
        document.toggleClipMute()
        #expect(!document.isActiveClipMuted && document.audio.sections.isEmpty)
        document.setClipVolume(0.5)
        document.undo()
        #expect(document.audio.sections.isEmpty)
        document.close()
    }

    @Test func deletingTheLastClipLeavesThePlayheadAtTheEndOfWhatRemains() async throws {
        let document = try await openDocument()
        document.seek(toSource: 4); document.split()
        document.deleteSelection()
        #expect(abs(document.playhead - 4) < 0.05 && document.activeClip != nil)
        document.close()
    }

    @Test func aVideoWithoutSoundSaysSoInsteadOfDoingNothing() async throws {
        let document = try await openDocument()
        #expect(document.soundTrackCount == 0)
        document.toggleClipMute()
        #expect(document.notice?.tone == .warning && !document.canUndo)
        document.close()
    }

    @Test func musicIsMovedTrimmedAndLoopedFromTheTimeline() async throws {
        let (document, tone) = try await openWithSound()
        document.setMusic(tone)
        #expect(await waitUntil { document.musicSpan != nil && !document.musicWaveform.isEmpty })
        #expect(document.musicSpan == TimeSpan(0, document.editedDuration) || abs((document.musicSpan?.end ?? 0) - 6) < 0.1)
        document.moveMusic(to: 2)
        #expect(document.audio.musicStart == 2 && abs((document.musicSpan?.start ?? 0) - 2) < 0.01)
        document.trimMusic(to: TimeSpan(3, 5))
        #expect(abs(document.audio.musicOffset - 1) < 0.01 && abs((document.musicSpan?.start ?? 0) - 3) < 0.01 && abs((document.musicSpan?.duration ?? 0) - 2) < 0.01,
                "trimming the front skips into the file")
        document.trimMusic(to: TimeSpan(0.5, 5))
        #expect(document.audio.musicOffset == 0 && abs((document.musicSpan?.start ?? 0) - 2) < 0.01, "there is nothing before the start of the file")
        document.setMusicLoops(true)
        #expect(abs((document.musicSpan?.end ?? 0) - document.editedDuration) < 0.01)
        document.resetMusicTiming()
        #expect(document.audio.musicStart == 0 && document.audio.musicOffset == 0)
        document.setFade(in: 1); document.setFade(out: 99)
        #expect(document.audio.fadeIn == 1 && document.audio.fadeOut == StudioAudio.maximumFade)
        document.resetAllEdits()
        #expect(document.audio == StudioAudio() && document.musicSpan == nil)
        document.undo()
        #expect(document.audio.musicPath == tone.path && document.audio.fadeIn == 1)
        document.close()
    }

    @Test func theTimelineDrawsItsSoundAndMusicLanes() async throws {
        let (document, tone) = try await openWithSound()
        document.setMusic(tone); document.setFade(in: 1); document.seek(toSource: 3); document.split(); document.setClipVolume(0.4)
        #expect(await waitUntil { !document.waveform.isEmpty && !document.musicWaveform.isEmpty && document.thumbnails.count == 36 })
        try StudioScreenTests.save(document, name: "9-sound-lanes", tab: .audio)
        try StudioScreenTests.save(document, name: "10-sound-lanes-light", tab: .audio, dark: false)
        document.close()
    }
}
