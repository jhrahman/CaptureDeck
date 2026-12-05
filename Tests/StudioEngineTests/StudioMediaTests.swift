import ImageIO
import AVFoundation
import CoreGraphics
import Foundation
import RecordingEngine
import Testing
@testable import StudioEngine

/// One short demo clip, drawn once for all the tests, even when several ask at the same moment.
actor Fixture {
    static let shared = Fixture()
    private var making: Task<URL, Error>?
    func clip() async throws -> URL {
        if let making { return try await making.value }
        let task = Task { () -> URL in
            let made = FileManager.default.temporaryDirectory.appendingPathComponent("studio-fixture-\(UUID().uuidString).mp4")
            try await DemoClip.generate(to: made, seconds: 6)
            return made
        }
        making = task
        return try await task.value
    }
}

func temporaryURL(_ ext: String) -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("studio-\(UUID().uuidString).\(ext)") }

/// A small grid of pixels from the frame at `seconds`.
func pixels(_ asset: AVAsset, at seconds: Double) async throws -> [UInt8] {
    let generator = AVAssetImageGenerator(asset: asset)
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    let image = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
    var bytes = [UInt8](repeating: 0, count: 32 * 18 * 4)
    let context = CGContext(data: &bytes, width: 32, height: 18, bitsPerComponent: 8, bytesPerRow: 32 * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.interpolationQuality = .medium
    context.draw(image, in: CGRect(x: 0, y: 0, width: 32, height: 18))
    return bytes
}

/// How different two frames look: 0 is identical, bigger is more different.
func difference(_ a: [UInt8], _ b: [UInt8]) -> Double {
    zip(a, b).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(a.count)
}

struct StudioMediaTests {
    @Test func theDemoClipIsRealVideoOfTheRightSizeAndLength() async throws {
        let asset = AVURLAsset(url: try await Fixture.shared.clip())
        let video = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let size = try await video.load(.naturalSize)
        let length = try await asset.load(.duration).seconds
        #expect(size == DemoClip.size && abs(length - 6) < 0.1)
    }

    @Test func theEditedVideoHasTheLengthTheTimelineSays() async throws {
        let asset = AVURLAsset(url: try await Fixture.shared.clip())
        var timeline = EditTimeline(sourceDuration: 6)
        timeline.cut(TimeSpan(2, 3))
        timeline.setSpeed(2, over: TimeSpan(4, 6))        // 6 s - 1 s cut - 1 s saved by 2x
        let composition = try await StudioComposition.build(asset: asset, timeline: timeline)
        #expect(abs(composition.duration.seconds - timeline.editedDuration) < 0.06)
        #expect(abs(timeline.editedDuration - 4) < 0.0001)
        #expect(try await composition.loadTracks(withMediaType: .video).count == 1)
    }

    @Test func eachMomentOfTheEditedVideoIsTheMomentOfTheOriginalThatTheMappingPromises() async throws {
        let asset = AVURLAsset(url: try await Fixture.shared.clip())
        var timeline = EditTimeline(sourceDuration: 6)
        timeline.cut(TimeSpan(1, 2.5))
        timeline.setSpeed(2, over: TimeSpan(3, 5))
        let composition = try await StudioComposition.build(asset: asset, timeline: timeline)
        let mapping = timeline.mapping
        for edited in [0.5, 1.2, 2.2, 3.1] {
            let source = mapping.sourceTime(forEdited: edited)
            let shown = try await pixels(composition, at: edited)
            let promised = difference(shown, try await pixels(asset, at: source))
            let wrong = difference(shown, try await pixels(asset, at: min(5.9, source + 0.9)))
            #expect(promised < 4 && promised < wrong * 0.6, "edited \(edited)s should show source \(source)s: off by \(promised), a wrong moment would be off by \(wrong)")
        }
    }

    @Test func cuttingEverythingIsRefusedInWords() async throws {
        let asset = AVURLAsset(url: try await Fixture.shared.clip())
        var timeline = EditTimeline(sourceDuration: 6)
        timeline.cut(TimeSpan(0, 6))
        await #expect(throws: StudioError.nothingLeft) { _ = try await StudioComposition.build(asset: asset, timeline: timeline) }
        await #expect(throws: StudioError.noVideo) { _ = try await StudioComposition.build(asset: AVMutableComposition(), timeline: EditTimeline(sourceDuration: 1)) }
    }

    @Test func anEditedVideoExportsAsMP4WithTheRightLengthAndPicture() async throws {
        let source = try await Fixture.shared.clip()
        let asset = AVURLAsset(url: source)
        var timeline = EditTimeline(sourceDuration: 6)
        timeline.cut(TimeSpan(2, 3)); timeline.setSpeed(2, over: TimeSpan(4, 6))
        let out = temporaryURL("mp4")
        defer { try? FileManager.default.removeItem(at: out) }
        let reports = Reports()
        try await StudioExporter.export(asset: asset, sourceURL: source, timeline: timeline, to: out, format: .mp4, quality: .original) { reports.add($0) }
        let result = AVURLAsset(url: out)
        #expect(abs(try await result.load(.duration).seconds - 4) < 0.15)
        #expect(try await result.loadTracks(withMediaType: .video).count == 1)
        #expect(reports.values.last == 1 && reports.values == reports.values.sorted())
        // The exported picture at 0.5 s is the original at 0.5 s.
        let same = difference(try await pixels(result, at: 0.5), try await pixels(asset, at: 0.5))
        #expect(same < 6, "the export's first moments differ from the original by \(same)")
    }

    @Test func anUneditedVideoIsCopiedAsItIsAndAMOVIsOffered() async throws {
        let source = try await Fixture.shared.clip()
        let asset = AVURLAsset(url: source)
        let timeline = EditTimeline(sourceDuration: 6)
        for format in [ExportFormat.mp4, .mov] {
            let out = temporaryURL(format.fileExtension)
            defer { try? FileManager.default.removeItem(at: out) }
            try await StudioExporter.export(asset: asset, sourceURL: source, timeline: timeline, to: out, format: format, quality: .original) { _ in }
            #expect(abs(try await AVURLAsset(url: out).load(.duration).seconds - 6) < 0.1)
        }
    }

    @Test func aTrimmedVideoExportsToTheTrimmedLength() async throws {
        let source = try await Fixture.shared.clip()
        var timeline = EditTimeline(sourceDuration: 6)
        timeline.setTrim(TimeSpan(1, 4))
        let out = temporaryURL("mov")
        defer { try? FileManager.default.removeItem(at: out) }
        try await StudioExporter.export(asset: AVURLAsset(url: source), sourceURL: source, timeline: timeline, to: out, format: .mov, quality: .smaller) { _ in }
        #expect(abs(try await AVURLAsset(url: out).load(.duration).seconds - 3) < 0.15)
    }

    @Test func anEditedVideoExportsAsAnAnimatedGIFOfTheEditedLength() async throws {
        let source = try await Fixture.shared.clip()
        var timeline = EditTimeline(sourceDuration: 6)
        timeline.cut(TimeSpan(0, 2))                      // 4 s left
        let out = temporaryURL("gif")
        defer { try? FileManager.default.removeItem(at: out) }
        try await StudioExporter.export(asset: AVURLAsset(url: source), sourceURL: source, timeline: timeline, to: out, format: .gif, quality: .original,
                                        gif: GIFOptions(frameRate: 10, maximumWidth: 320)) { _ in }
        let file = try #require(CGImageSourceCreateWithURL(out as CFURL, nil))
        #expect(CGImageSourceGetCount(file) == 40)
    }

    @Test func aFailedExportLeavesNothingBehind() async throws {
        let source = try await Fixture.shared.clip()
        var timeline = EditTimeline(sourceDuration: 6)
        timeline.cut(TimeSpan(1, 2))
        let out = URL(fileURLWithPath: "/nonexistent-folder-\(UUID().uuidString)/out.mp4")
        await #expect(throws: (any Error).self) {
            try await StudioExporter.export(asset: AVURLAsset(url: source), sourceURL: source, timeline: timeline, to: out, format: .mp4, quality: .original) { _ in }
        }
        #expect(!FileManager.default.fileExists(atPath: out.path))
    }
}

final class Reports: @unchecked Sendable {
    private let lock = NSLock()
    private var all: [Double] = []
    func add(_ v: Double) { lock.withLock { all.append(v) } }
    var values: [Double] { lock.withLock { all } }
}

/// The demo clip with a steady 440 Hz tone, to check that sound survives editing.
actor SoundFixture {
    static let shared = SoundFixture()
    private var making: Task<URL, Error>?

    func clip() async throws -> URL {
        if let making { return try await making.value }
        let task = Task { try await Self.make() }
        making = task
        return try await task.value
    }

    private static func make() async throws -> URL {
        let video = try await Fixture.shared.clip()
        let tone = temporaryURL("m4a")
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        do {                                   // the file is only finished when it is released, so it must go out of scope before it is read
            let file = try AVAudioFile(forWriting: tone, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2])
            let frames = AVAudioFrameCount(48_000 * 6)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
            buffer.frameLength = frames
            for channel in 0..<2 { for i in 0..<Int(frames) { buffer.floatChannelData![channel][i] = 0.4 * sinf(2 * .pi * 440 * Float(i) / 48_000) } }
            try file.write(from: buffer)
        }

        let composition = AVMutableComposition()
        let videoAsset = AVURLAsset(url: video), toneAsset = AVURLAsset(url: tone)       // kept alive: a track does not keep its asset alive
        let sourceVideo = try #require(try await videoAsset.loadTracks(withMediaType: .video).first)
        let sourceAudio = try #require(try await toneAsset.loadTracks(withMediaType: .audio).first)
        try composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!
            .insertTimeRange(CMTimeRange(start: .zero, duration: CMTime(seconds: 6, preferredTimescale: 600)), of: sourceVideo, at: .zero)
        try composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)!
            .insertTimeRange(CMTimeRange(start: .zero, duration: CMTime(seconds: 6, preferredTimescale: 600)), of: sourceAudio, at: .zero)
        let made = temporaryURL("mov")
        try await StudioEncoder(composition: composition, to: made, container: .mov, quality: .original) { _ in }.run()
        withExtendedLifetime((videoAsset, toneAsset)) {}          // the sources must outlive the export
        let level = try await loudness(of: AVURLAsset(url: made))
        try #require(level > 0.1, "the fixture itself should carry sound (level \(level))")
        return made
    }
}

/// The loudness (0...1) of the first audio track, decoded from the file.
func loudness(of asset: AVAsset) async throws -> Double {
    let track = try #require(try await asset.loadTracks(withMediaType: .audio).first)
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16,
        AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
    reader.add(output)
    reader.startReading()
    var sum = 0.0, count = 0.0
    while let sample = output.copyNextSampleBuffer(), let block = CMSampleBufferGetDataBuffer(sample) {
        var length = 0
        var pointer: UnsafeMutablePointer<Int8>?
        CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &pointer)
        pointer?.withMemoryRebound(to: Int16.self, capacity: length / 2) { for i in 0..<(length / 2) { let v = Double($0[i]) / 32768; sum += v * v; count += 1 } }
    }
    return count > 0 ? (sum / count).squareRoot() : 0
}

struct StudioSoundTests {
    @Test func soundIsKeptThroughACutAndASpeedUpAtTheRightLengthAndRate() async throws {
        let source = try await SoundFixture.shared.clip()
        let asset = AVURLAsset(url: source)
        let before = try await asset.loadTracks(withMediaType: .audio).count
        #expect(before == 1)
        var timeline = EditTimeline(sourceDuration: 6)
        timeline.cut(TimeSpan(0, 1)); timeline.setSpeed(2, over: TimeSpan(2, 4))        // 6 - 1 - 1 = 4 s
        let out = temporaryURL("mp4")
        defer { try? FileManager.default.removeItem(at: out) }
        try await StudioExporter.export(asset: asset, sourceURL: source, timeline: timeline, to: out, format: .mp4, quality: .original) { _ in }
        let result = AVURLAsset(url: out)
        let audio = try #require(try await result.loadTracks(withMediaType: .audio).first)
        let length = try await result.load(.duration).seconds
        let clock = try await audio.load(.naturalTimeScale)
        let level = try await loudness(of: result)
        let videoTracks = try await result.loadTracks(withMediaType: .video).count
        #expect(abs(length - 4) < 0.2, "length \(length)")
        #expect(clock == 48_000, "the audio clock should be its sample rate, or some players play it silent; it is \(clock)")
        #expect(level > 0.1, "the exported sound is silent (level \(level))")
        #expect(videoTracks == 1)
    }

    @Test func aSpeedUpWithoutSoundStillExportsAtFullSize() async throws {
        let source = try await Fixture.shared.clip()
        var timeline = EditTimeline(sourceDuration: 6)
        timeline.setSpeed(2, over: TimeSpan(0, 6))
        let out = temporaryURL("mp4")
        defer { try? FileManager.default.removeItem(at: out) }
        try await StudioExporter.export(asset: AVURLAsset(url: source), sourceURL: source, timeline: timeline, to: out, format: .mp4, quality: .original) { _ in }
        let result = AVURLAsset(url: out)
        let track = try #require(try await result.loadTracks(withMediaType: .video).first)
        let size = try await track.load(.naturalSize)
        let length = try await result.load(.duration).seconds
        #expect(size == DemoClip.size)
        #expect(abs(length - 3) < 0.15, "length \(length)")
    }
}
