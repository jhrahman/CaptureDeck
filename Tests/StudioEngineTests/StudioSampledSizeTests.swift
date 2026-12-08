import AVFoundation
import EditorEngine
import Foundation
import RecordingEngine
import Testing
@testable import StudioEngine

struct StudioSampledSizeTests {
    private func check(seconds: Double, within: ClosedRange<Double>) async throws {
        let source = temporaryURL("mp4"), out = temporaryURL("mp4")
        defer { try? FileManager.default.removeItem(at: source); try? FileManager.default.removeItem(at: out) }
        try await DemoClip.generate(to: source, seconds: seconds)
        let timeline = EditTimeline(sourceDuration: seconds)
        let label = StudioAnnotation(kind: .text, span: TimeSpan(4, 7))
        for notes in [[], [label]] {
            let said = try await StudioExporter.sampledBytes(asset: AVURLAsset(url: source), timeline: timeline, quality: .original, scale: .p720, annotations: notes)
            try await StudioExporter.export(asset: AVURLAsset(url: source), sourceURL: source, timeline: timeline, to: out, format: .mp4, quality: .original, annotations: notes, scale: .p720) { _ in }
            let real = Int64((try FileManager.default.attributesOfItem(atPath: out.path)[.size] as? Int) ?? 0)
            #expect(real > 0 && within.contains(Double(said) / Double(real)), "\(seconds) s: said \(said), saved \(real)")
        }
    }

    @Test func aShortVideoWithSomethingDrawnOnItIsMeasuredClosely() async throws { try await check(seconds: 7, within: 0.85...1.15) }

    /// Only stretches are encoded, all inside the video: a rougher answer, but never the failure that reading past the end gave.
    @Test func aLongerVideoIsMeasuredFromStretchesOfIt() async throws { try await check(seconds: 24, within: 0.4...2) }

    /// The size is measured again on every change, so measurements are cancelled often and at any moment.
    @Test func cancellingAMeasurementAtAnyMomentIsSafe() async throws {
        let source = temporaryURL("mp4")
        defer { try? FileManager.default.removeItem(at: source) }
        try await DemoClip.generate(to: source, seconds: 6)
        for delay in (0..<60).map({ $0 * 7 % 300 }) {
            let task = Task { try await StudioExporter.sampledBytes(asset: AVURLAsset(url: source), timeline: EditTimeline(sourceDuration: 6), quality: .original) }
            if delay > 0 { try await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000) }
            task.cancel()
            _ = await task.result
        }
    }

    /// A GIF measured from a sample against the one really written: short and long, plain and with a background, two sizes and rates.
    @Test(arguments: [(3.0, 12, 960, false), (7.0, 25, 960, true), (12.0, 15, 640, false), (12.0, 15, 640, true), (30.0, 10, 480, true)])
    func theMeasuredGIFSizeIsCloseToWhatIsReallySaved(seconds: Double, rate: Int, width: Int, framed: Bool) async throws {
        let source = temporaryURL("mp4"), out = temporaryURL("gif")
        defer { try? FileManager.default.removeItem(at: source); try? FileManager.default.removeItem(at: out) }
        try await DemoClip.generate(to: source, seconds: seconds)
        let timeline = EditTimeline(sourceDuration: seconds)
        let options = GIFOptions(frameRate: rate, maximumWidth: width)
        let framing = framed ? BeautifyStyle.looks[2].style : nil
        let said = try await StudioExporter.sampledGIFBytes(asset: AVURLAsset(url: source), timeline: timeline, gif: options, framing: framing)
        try await StudioExporter.export(asset: AVURLAsset(url: source), sourceURL: source, timeline: timeline, to: out, format: .gif, quality: .original, gif: options, framing: framing) { _ in }
        let real = FileSizeText.size(of: out)
        #expect(real > 0 && (0.8...1.2).contains(Double(said) / Double(real)), "\(seconds) s \(rate) fps \(width) px: said \(said), saved \(real)")
        print("GIFSIZE \(seconds)s \(rate)fps \(width)px framed \(framed): said \(said) saved \(real) ratio \(Double(said) / Double(real))")
    }

    /// With sound there are two streams being read at once, where a badly timed cancel can leave a reader waiting for ever.
    @Test(.timeLimit(.minutes(3))) func cancellingAMeasurementOfAVideoWithSoundIsSafeToo() async throws {
        let silent = temporaryURL("mp4"), tone = temporaryURL("caf"), source = temporaryURL("mp4")
        defer { for file in [silent, tone, source] { try? FileManager.default.removeItem(at: file) } }
        try await DemoClip.generate(to: silent, seconds: 6)
        do {
            let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
            let file = try AVAudioFile(forWriting: tone, settings: format.settings)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48_000 * 6)!
            buffer.frameLength = buffer.frameCapacity
            for i in 0..<Int(buffer.frameLength) { buffer.floatChannelData![0][i] = 0.4 * sin(Float(i) * 0.06) }
            try file.write(from: buffer)
        }
        try await StudioExporter.export(asset: AVURLAsset(url: silent), sourceURL: silent, timeline: EditTimeline(sourceDuration: 6), to: source, format: .mp4,
                                        quality: .original, audio: StudioAudio(musicPath: tone.path)) { _ in }
        #expect(try await AVURLAsset(url: source).loadTracks(withMediaType: .audio).count == 1)
        for delay in (0..<150).map({ $0 * 7 % 400 }) {
            let task = Task { try await StudioExporter.sampledBytes(asset: AVURLAsset(url: source), timeline: EditTimeline(sourceDuration: 6), quality: .original) }
            if delay > 0 { try await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000) }
            task.cancel()
            _ = await task.result
        }
        _ = try await StudioExporter.sampledBytes(asset: AVURLAsset(url: source), timeline: EditTimeline(sourceDuration: 6), quality: .original)
    }
}
