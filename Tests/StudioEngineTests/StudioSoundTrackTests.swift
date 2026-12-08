import AVFoundation
import Foundation
import RecordingEngine
import Testing
@testable import StudioEngine

/// A 6 second video with two sound tracks, like a recording of the Mac's sound and the microphone: a low tone and a high tone.
actor TwoTracks {
    static let shared = TwoTracks()
    private var making: Task<URL, Error>?
    func clip() async throws -> URL {
        if let making { return try await making.value }
        let task = Task { () -> URL in
            let video = temporaryURL("mp4"), tone = try makeTone(seconds: 6), out = temporaryURL("mov")
            try await DemoClip.generate(to: video, seconds: 6)
            try await Self.write(video: AVURLAsset(url: video), sound: AVURLAsset(url: tone), to: out)
            return out
        }
        making = task
        return try await task.value
    }
}

extension TwoTracks {
    /// Written as the recorder writes: one movie, with a separate sound track for each source.
    static func write(video: AVAsset, sound: AVAsset, to out: URL) async throws {
        let picture = try await video.loadTracks(withMediaType: .video)[0]
        let tone = try await sound.loadTracks(withMediaType: .audio)[0]
        let writer = try AVAssetWriter(outputURL: out, fileType: .mov)
        let videoReader = try AVAssetReader(asset: video)
        let videoOutput = AVAssetReaderTrackOutput(track: picture, outputSettings: nil)
        videoReader.add(videoOutput)
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: try await picture.load(.formatDescriptions).first)
        writer.add(videoInput)
        var feeds: [(AVAssetReader, AVAssetReaderOutput, AVAssetWriterInput)] = [(videoReader, videoOutput, videoInput)]
        for _ in 0..<2 {
            let reader = try AVAssetReader(asset: sound)
            let output = AVAssetReaderTrackOutput(track: tone, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
                                                                                AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
            reader.add(output)
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 96_000])
            writer.add(input)
            feeds.append((reader, output, input))
        }
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        feeds.forEach { _ = $0.0.startReading() }
        await withTaskGroup(of: Void.self) { group in
            for (index, feed) in feeds.enumerated() {
                let box = Feed(output: feed.1, input: feed.2)
                group.addTask {
                    let queue = DispatchQueue(label: "two-tracks-\(index)")
                    await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                        box.input.requestMediaDataWhenReady(on: queue) {
                            while box.input.isReadyForMoreMediaData {
                                guard let sample = box.output.copyNextSampleBuffer(), box.input.append(sample) else {
                                    box.input.markAsFinished(); done.resume(); return
                                }
                            }
                        }
                    }
                }
            }
        }
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? StudioError.noVideo }
    }

    private struct Feed: @unchecked Sendable { let output: AVAssetReaderOutput; let input: AVAssetWriterInput }
}

struct StudioSoundTrackTests {
    private func export(_ audio: StudioAudio, timeline: EditTimeline = EditTimeline(sourceDuration: 6), source: URL? = nil, mixes: Bool = false) async throws -> AVURLAsset {
        let two = try await TwoTracks.shared.clip()
        let from = source ?? two
        let out = temporaryURL("mp4")
        try await StudioExporter.export(asset: AVURLAsset(url: from), sourceURL: from, timeline: timeline, to: out, format: .mp4, quality: .original, audio: audio, mixesSoundTracks: mixes) { _ in }
        return AVURLAsset(url: out)
    }

    @Test func theSourceReallyHasTwoTracks() async throws {
        #expect(try await AVURLAsset(url: try await TwoTracks.shared.clip()).loadTracks(withMediaType: .audio).count == 2)
    }

    @Test func eachTrackCanBeMutedOrTurnedDownByItself() async throws {
        var oneMuted = StudioAudio(); oneMuted.setMix(TrackMix(muted: true), ofTrack: 1)
        var bothMuted = oneMuted; bothMuted.setMix(TrackMix(muted: true), ofTrack: 0)
        var half = StudioAudio(); half.setMix(TrackMix(volume: 0.5), ofTrack: 0); half.setMix(TrackMix(volume: 0.5), ofTrack: 1)
        let plain = try await loudness(try await export(StudioAudio(originalVolume: 0.999)), from: 1, to: 5)
        let one = try await loudness(try await export(oneMuted), from: 1, to: 5)
        let none = try await loudness(try await export(bothMuted), from: 1, to: 5)
        let halved = try await loudness(try await export(half), from: 1, to: 5)
        #expect(abs(one / plain - 0.5) < 0.12, "one of two equal tracks left: \(one) against \(plain)")
        #expect(abs(halved / plain - 0.5) < 0.12, "both at half: \(halved) against \(plain)")
        #expect(none < 0.005, "both muted: \(none)")
    }

    @Test func aClipsVolumeStaysWithItsMomentThroughCutsAndSpeed() async throws {
        var audio = StudioAudio()
        for track in 0..<2 { audio.setSectionVolume(0, track: track, over: TimeSpan(4, 5)) }
        var timeline = EditTimeline(sourceDuration: 6)
        timeline.cut(TimeSpan(1, 3))                          // 4...5 of the original is now at 2...3
        let out = try await export(audio, timeline: timeline)
        #expect(try await loudness(out, from: 2.15, to: 2.85) < 0.02, "the muted second moved with the cut")
        #expect(try await loudness(out, from: 0.2, to: 0.9) > 0.1)
        #expect(try await loudness(out, from: 3.2, to: 3.9) > 0.1)
    }

    @Test func theSoundFadesInAndOut() async throws {
        var audio = StudioAudio(); audio.fadeIn = 2; audio.fadeOut = 2
        let out = try await export(audio)
        let start = try await loudness(out, from: 0, to: 0.3), middle = try await loudness(out, from: 2.5, to: 3.5), end = try await loudness(out, from: 5.7, to: 6)
        #expect(start < middle * 0.25 && end < middle * 0.25, "quiet at the ends: \(start) \(middle) \(end)")
    }

    @Test func musicCanStartLaterBeTrimmedRepeatAndFade() async throws {
        let tone = try makeTone(seconds: 1)
        let silent = try await Fixture.shared.clip()
        var audio = StudioAudio(musicPath: tone.path)
        audio.musicStart = 2
        var out = try await export(audio, source: silent)
        #expect(try await loudness(out, from: 0.2, to: 1.7) < 0.01)
        #expect(try await loudness(out, from: 2.2, to: 2.8) > 0.15)
        #expect(try await loudness(out, from: 3.5, to: 5.5) < 0.01, "a one second file plays once")
        audio.musicLoops = true
        out = try await export(audio, source: silent)
        #expect(try await loudness(out, from: 4.2, to: 5.8) > 0.15, "repeated to the end")
        audio.musicLength = 1.5
        out = try await export(audio, source: silent)
        #expect(try await loudness(out, from: 4.2, to: 5.8) < 0.01, "stopped where it was trimmed")
        audio.musicLength = nil; audio.musicFadeOut = 2
        out = try await export(audio, source: silent)
        let tail = try await loudness(out, from: 5.7, to: 6), body = try await loudness(out, from: 2.5, to: 3.5)
        #expect(tail < body * 0.35)
        audio.musicMuted = true
        out = try await export(audio, source: silent)
        #expect(try await loudness(out, from: 2.2, to: 5.8) < 0.005)
    }

    @Test func musicPlacedPastTheEndOfAShortenedVideoDoesNotTouchTheOtherTracks() async throws {
        let tone = try makeTone(seconds: 3)
        var audio = StudioAudio(musicPath: tone.path, musicVolume: 0)
        audio.musicStart = 5
        var timeline = EditTimeline(sourceDuration: 6)
        timeline.setTrim(TimeSpan(0, 3))
        let out = try await export(audio, timeline: timeline)
        #expect(try await loudness(out, from: 0.5, to: 2.5) > 0.2, "the video's own sound must not be given the music's volume")
    }

    @Test func anUntouchedTwoTrackVideoIsPutIntoOneTrackOnlyWhenAsked() async throws {
        let apart = try await export(StudioAudio())
        let together = try await export(StudioAudio(), mixes: true)
        #expect(try await apart.loadTracks(withMediaType: .audio).count == 2)
        #expect(try await together.loadTracks(withMediaType: .audio).count == 1)
        #expect(try await loudness(together, from: 1, to: 5) > 0.3)
        #expect(abs(try await together.load(.duration).seconds - 6) < 0.2)
    }

    @Test func projectsSavedBeforeTheseSettingsStillLoadAndNewOnesRoundTrip() throws {
        let old = #"{"musicPath":"/a.m4a","musicVolume":0.5,"originalVolume":0.8}"#
        let loaded = try JSONDecoder().decode(StudioAudio.self, from: Data(old.utf8))
        #expect(loaded == StudioAudio(musicPath: "/a.m4a", musicVolume: 0.5, originalVolume: 0.8))
        var full = loaded
        full.setMix(TrackMix(volume: 1.5, muted: true), ofTrack: 1); full.setSectionVolume(0.2, track: 0, over: TimeSpan(1, 2))
        full.fadeIn = 1; full.musicStart = 2; full.musicLoops = true; full.musicLength = 3
        #expect(try JSONDecoder().decode(StudioAudio.self, from: JSONEncoder().encode(full)) == full)
    }

    @Test func settingAClipBackToNormalLeavesNothingBehind() {
        var audio = StudioAudio()
        audio.setSectionVolume(0.5, track: 0, over: TimeSpan(0, 4))
        audio.setSectionVolume(0, track: 0, over: TimeSpan(1, 2))
        #expect(audio.sections.map(\.span) == [TimeSpan(0, 1), TimeSpan(1, 2), TimeSpan(2, 4)] && !audio.isDefault)
        audio.setSectionVolume(1, track: 0, over: TimeSpan(0, 4))
        #expect(audio.sections.isEmpty && audio.isDefault)
        audio.setMix(TrackMix(muted: true), ofTrack: 1); audio.setMix(TrackMix(), ofTrack: 1)
        #expect(audio.tracks.isEmpty && audio.isDefault)
    }

    @Test func twoTracksEachGiveTheirOwnWaveform() async throws {
        let asset = AVURLAsset(url: try await TwoTracks.shared.clip())
        let first = await Waveform.peaks(of: asset, buckets: 50, track: 0), second = await Waveform.peaks(of: asset, buckets: 50, track: 1)
        #expect(first.count == 50 && second.count == 50)
        #expect(await Waveform.peaks(of: asset, buckets: 50, track: 2).isEmpty)
    }
}
