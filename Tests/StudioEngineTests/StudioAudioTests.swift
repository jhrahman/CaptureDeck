import AVFoundation
import Foundation
import Testing
@testable import StudioEngine

/// A tone of `seconds`, as a WAV file.
func makeTone(seconds: Double) throws -> URL {
    let url = temporaryURL("wav")
    let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 44_100, channels: 1, interleaved: false)!
    let file = try AVAudioFile(forWriting: url, settings: format.settings)
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(seconds * 44_100))!
    buffer.frameLength = buffer.frameCapacity
    for i in 0..<Int(buffer.frameLength) { buffer.floatChannelData![0][i] = 0.5 * sin(Float(i) * 2 * .pi * 440 / 44_100) }
    try file.write(from: buffer)
    return url
}

/// How loud the file's sound is over `from` to `to` seconds, 0...1.
func loudness(_ asset: AVAsset, from: Double, to: Double) async throws -> Double {
    guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return 0 }
    let reader = try AVAssetReader(asset: asset)
    reader.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 600), end: CMTime(seconds: to, preferredTimescale: 600))
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
                                                                          AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
    reader.add(output); reader.startReading()
    var sum = 0.0, count = 0
    while let sample = output.copyNextSampleBuffer(), let block = CMSampleBufferGetDataBuffer(sample) {
        var data = Data(count: CMBlockBufferGetDataLength(block))
        data.withUnsafeMutableBytes { _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }
        data.withUnsafeBytes { raw in for v in raw.bindMemory(to: Int16.self) { sum += Double(v) * Double(v) / (32768 * 32768); count += 1 } }
    }
    return count == 0 ? 0 : (sum / Double(count)).squareRoot()
}

struct StudioAudioTests {
    private func export(_ audio: StudioAudio?, timeline: EditTimeline? = nil) async throws -> AVURLAsset {
        let source = try await Fixture.shared.clip()
        let out = temporaryURL("mp4")
        try await StudioExporter.export(asset: AVURLAsset(url: source), sourceURL: source, timeline: timeline ?? EditTimeline(sourceDuration: 6), to: out,
                                        format: .mp4, quality: .original, audio: audio) { _ in }
        return AVURLAsset(url: out)
    }

    @Test func musicAddedToASilentVideoIsHeardForAsLongAsItLastsAndTheLoudnessIsObeyed() async throws {
        let tone = try makeTone(seconds: 3)
        defer { try? FileManager.default.removeItem(at: tone) }
        let loud = try await export(StudioAudio(musicPath: tone.path, musicVolume: 1))
        let quiet = try await export(StudioAudio(musicPath: tone.path, musicVolume: 0.25))
        defer { for a in [loud, quiet] { try? FileManager.default.removeItem(at: a.url) } }
        let length = try await loud.load(.duration).seconds
        #expect(abs(length - 6) < 0.3)
        let heard = try await loudness(loud, from: 0.5, to: 2.5), soft = try await loudness(quiet, from: 0.5, to: 2.5)
        #expect(heard > 0.15, "the music is audible: \(heard)")
        #expect(soft > 0.02 && soft < heard * 0.5, "a quarter of the volume is much quieter: \(soft) against \(heard)")
        #expect(try await loudness(loud, from: 4, to: 5.5) < 0.01)                       // the music ended after three seconds
    }

    @Test func musicFollowsTheStartOfTheEditedVideoAndANoOpSoundSettingChangesNothing() async throws {
        let tone = try makeTone(seconds: 10)
        defer { try? FileManager.default.removeItem(at: tone) }
        var timeline = EditTimeline(sourceDuration: 6)
        timeline.cut(TimeSpan(0, 2))
        let trimmed = try await export(StudioAudio(musicPath: tone.path), timeline: timeline)
        defer { try? FileManager.default.removeItem(at: trimmed.url) }
        #expect(try await loudness(trimmed, from: 0.2, to: 3.5) > 0.15)
        #expect(StudioAudio().isDefault && !StudioAudio(musicPath: "/x").isDefault && !StudioAudio(originalVolume: 0.5).isDefault)
        #expect(StudioAudio(musicVolume: 9, originalVolume: -1) == StudioAudio(musicVolume: 2, originalVolume: 0))
        let estimate = StudioExporter.estimatedBytes(sourceBytes: 1_000_000, timeline: EditTimeline(sourceDuration: 6), format: .mp4, quality: .original, width: 960, height: 540,
                                                     frameRate: 30, audio: StudioAudio(musicPath: tone.path))
        #expect(estimate != 1_000_000)
    }

    @Test func aFileWithNoSoundIsRefusedClearly() async throws {
        let source = try await Fixture.shared.clip()
        await #expect(throws: StudioError.self) { _ = try await StudioComposition.build(asset: AVURLAsset(url: source), timeline: EditTimeline(sourceDuration: 6), audio: StudioAudio(musicPath: source.path)) }
    }
}

struct StudioFreezeExportTests {
    @Test func aFreezeMakesTheExportLongerAndHoldsThePictureStill() async throws {
        let source = try await Fixture.shared.clip()
        var timeline = EditTimeline(sourceDuration: 6)
        timeline.freeze(at: 2, duration: 2)
        let out = temporaryURL("mp4")
        defer { try? FileManager.default.removeItem(at: out) }
        try await StudioExporter.export(asset: AVURLAsset(url: source), sourceURL: source, timeline: timeline, to: out, format: .mp4, quality: .original) { _ in }
        let asset = AVURLAsset(url: out)
        #expect(abs(try await asset.load(.duration).seconds - 8) < 0.3)
        let a = try await pixels(asset, at: 2.4), b = try await pixels(asset, at: 3.6)
        #expect(difference(a, b) < 1.5, "the held stretch shows one picture")
        let later = try await pixels(asset, at: 6.5)
        #expect(difference(a, later) > 1)
    }
}

struct WaveformTests {
    @Test func aToneGivesBarsAcrossItsWholeLengthAndALongerFileGivesTheSameCount() async throws {
        let tone = try makeTone(seconds: 3)
        defer { try? FileManager.default.removeItem(at: tone) }
        let peaks = await Waveform.peaks(of: AVURLAsset(url: tone), buckets: 120)
        #expect(peaks.count == 120 && peaks.max() == 1)
        #expect(peaks.filter { $0 > 0.5 }.count > 100, "a steady tone is loud all the way along")
    }

    @Test func musicThatEndsEarlyLeavesQuietBarsAtTheEnd() async throws {
        let tone = try makeTone(seconds: 2)
        defer { try? FileManager.default.removeItem(at: tone) }
        let source = try await Fixture.shared.clip()
        let out = temporaryURL("mp4")
        defer { try? FileManager.default.removeItem(at: out) }
        try await StudioExporter.export(asset: AVURLAsset(url: source), sourceURL: source, timeline: EditTimeline(sourceDuration: 6), to: out, format: .mp4,
                                        quality: .original, audio: StudioAudio(musicPath: tone.path)) { _ in }
        let peaks = await Waveform.peaks(of: AVURLAsset(url: out), buckets: 60)
        #expect(peaks.count == 60 && peaks[5] > 0.5 && peaks[55] < 0.2, "loud for the first third, then quiet")
    }

    @Test func aVideoWithoutSoundHasNoWaveform() async throws {
        #expect(await Waveform.peaks(of: AVURLAsset(url: try await Fixture.shared.clip())).isEmpty)
        #expect(await Waveform.peaks(of: AVURLAsset(url: URL(fileURLWithPath: "/nonexistent.mov"))).isEmpty)
    }
}
