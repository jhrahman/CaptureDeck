import AVFoundation
import CoreImage
import Foundation
import ImageIO
import os
import Testing
@testable import StudioEngine

private let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])

/// A video drawn frame by frame: 2 seconds... at 10 frames a second.
private func video(in folder: URL, seconds: Double = 2, draw: @escaping (CGContext, Double) -> Void) async throws -> URL {
    let url = folder.appendingPathComponent("\(UUID().uuidString).mp4")
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 240,
        AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 4_000_000, AVVideoMaxKeyFrameIntervalKey: 1, AVVideoAllowFrameReorderingKey: false]])
    input.expectsMediaDataInRealTime = false
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 240])
    writer.add(input); writer.startWriting(); writer.startSession(atSourceTime: .zero)
    for index in 0..<Int(seconds * 10) {
        while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
        CVPixelBufferLockBaseAddress(buffer!, [])
        let c = CGContext(data: CVPixelBufferGetBaseAddress(buffer!), width: 320, height: 240, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer!),
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        draw(c, Double(index) / 10)
        CVPixelBufferUnlockBaseAddress(buffer!, [])
        adaptor.append(buffer!, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: 10))
    }
    input.markAsFinished()
    writer.endSession(atSourceTime: CMTime(seconds: seconds, preferredTimescale: 600))
    await writer.finishWriting()
    return url
}

/// A background that varies smoothly, as app windows and wallpapers often do.
private func gradient(_ c: CGContext) {
    let colors = [CGColor(red: 0.2, green: 0.3, blue: 0.7, alpha: 1), CGColor(red: 0.8, green: 0.6, blue: 0.4, alpha: 1)] as CFArray
    c.drawLinearGradient(CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 1])!, start: .zero, end: CGPoint(x: 320, y: 240), options: [])
}

/// The box, as fractions from the top left: around a mark at x 240..290, y (from the top) 20..50.
private let box = CGRect(x: 234.0 / 320, y: 14.0 / 240, width: 62.0 / 320, height: 42.0 / 240)
private func logo(_ c: CGContext) { c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(x: 240, y: 190, width: 50, height: 30)) }

struct EraseTests {
    private func export(_ url: URL, _ item: EraseItem, plates: [UUID: PlateFile] = [:], in folder: URL) async throws -> URL {
        var sequence = StudioSequence(clips: [SequenceClip(path: url.path, duration: 2)])
        sequence.erases = [item]
        sequence.plates = plates
        let out = folder.appendingPathComponent("\(UUID().uuidString).mp4")
        try await StudioExporter.export(asset: AVURLAsset(url: url), sourceURL: url, timeline: EditTimeline(sourceDuration: 2), to: out, format: .mp4, quality: .original, sequence: sequence) { _ in }
        return out
    }

    /// The largest colour difference from the clean picture at a grid of points inside the box.
    private func error(_ a: URL, _ b: URL, at time: Double) async throws -> Int {
        var worst = 0
        for x in [0.76, 0.79, 0.83, 0.87, 0.9] { for y in [0.09, 0.13, 0.18, 0.21] {
            let p = try await TestMedia.color(of: a, at: time, x: x, y: y), q = try await TestMedia.color(of: b, at: time, x: x, y: y)
            worst = max(worst, abs(p.r - q.r), abs(p.g - q.g), abs(p.b - q.b))
        } }
        return worst
    }

    @Test func aLogoOnASoftBackgroundIsFilledFromItsSurroundings() async throws {
        let folder = try TestMedia.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let marked = try await video(in: folder) { c, _ in gradient(c); logo(c) }
        let clean = try await video(in: folder) { c, _ in gradient(c) }
        let out = try await export(marked, EraseItem(span: TimeSpan(0, 2), rect: box), in: folder)
        let before = try await error(marked, clean, at: 0.5), after = try await error(out, clean, at: 0.5)
        print("fill: worst difference \(after) (with the logo \(before))")
        #expect(before > 100)
        #expect(after < 30, "\(after)")
        // Outside the box nothing changes, and outside its time the logo is still there.
        let elsewhere = try await TestMedia.color(of: out, at: 0.5, x: 0.2, y: 0.7), original = try await TestMedia.color(of: marked, at: 0.5, x: 0.2, y: 0.7)
        #expect(abs(elsewhere.r - original.r) < 8 && abs(elsewhere.b - original.b) < 8)
        let later = try await export(marked, EraseItem(span: TimeSpan(1, 2), rect: box), in: folder)
        #expect(try await TestMedia.color(of: later, at: 0.5, x: 0.83, y: 0.15).r > 230)
    }

    @Test func coverBlurAndPixelateEachDoTheirJob() async throws {
        let folder = try TestMedia.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let marked = try await video(in: folder) { c, _ in gradient(c); logo(c) }
        for method in [EraseItem.Method.cover, .blur, .pixelate] {
            var item = EraseItem(span: TimeSpan(0, 2), rect: box)
            item.method = method; item.color = TextColor(0, 1, 0); item.strength = 1
            let out = try await export(marked, item, in: folder)
            let inside = try await TestMedia.color(of: out, at: 0.5, x: 0.83, y: 0.15)
            if method == .cover { #expect(inside.g > 200 && inside.r < 60, "\(inside)") }
            else {
                // Somewhere over the logo's edges the picture is no longer what it was.
                var changed = 0
                for x in [0.755, 0.77, 0.83, 0.89, 0.9] { for y in [0.085, 0.1, 0.15, 0.19, 0.205] {
                    let now = try await TestMedia.color(of: out, at: 0.5, x: x, y: y), was = try await TestMedia.color(of: marked, at: 0.5, x: x, y: y)
                    if abs(now.r - was.r) + abs(now.g - was.g) + abs(now.b - was.b) > 30 { changed += 1 }
                } }
                #expect(changed >= 6, "\(method) changed only \(changed) of 25 points")
            }
        }
    }

    @Test func aPopupIsReplacedByWhatWasThereAtOtherMoments() async throws {
        let folder = try TestMedia.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        // A detailed background that no fill could guess, and a popup over it for part of the time.
        func stripes(_ c: CGContext) { gradient(c); c.setFillColor(CGColor(gray: 0, alpha: 1)); for i in 0..<16 { c.fill(CGRect(x: i * 20, y: 0, width: 8, height: 240)) } }
        let popped = try await video(in: folder) { c, t in stripes(c); if t >= 0.8, t < 1.4 { logo(c) } }
        let clean = try await video(in: folder) { c, _ in stripes(c) }
        var item = EraseItem(span: TimeSpan(0.8, 1.4), rect: box)
        item.method = .background
        let made = try await PlateBuilder.make(from: popped, covered: { time in (time >= 0.8 && time < 1.4) ? box : nil }, union: box)
        let plate = folder.appendingPathComponent("plate.png")
        let file = CGImageDestinationCreateWithURL(plate as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(file, made.image, nil); CGImageDestinationFinalize(file)
        let out = try await export(popped, item, plates: [item.id: PlateFile(path: plate.path, area: made.area)], in: folder)
        let worst = try await error(out, clean, at: 1.0)
        #expect(worst < 40, "\(worst)")
        item.method = .fill
        let filled = try await export(popped, item, in: folder)
        #expect(try await error(filled, clean, at: 1.0) > worst, "other moments should beat a plain fill on stripes")
    }

    @Test func aSpotCoveredThroughoutSaysSoInsteadOfGuessing() async throws {
        let folder = try TestMedia.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let marked = try await video(in: folder) { c, _ in gradient(c); logo(c) }
        await #expect(throws: StudioError.self) { try await PlateBuilder.make(from: marked, covered: { _ in box }, union: box) }
    }

    @Test func theBoxFollowsAMovingSquareAndStopsWhenCancelled() async throws {
        let folder = try TestMedia.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let moving = try await video(in: folder) { c, t in
            c.setFillColor(CGColor(gray: 0.85, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 320, height: 240))
            let x = 30 + t * 100
            c.setFillColor(CGColor(red: 0.8, green: 0.1, blue: 0.1, alpha: 1)); c.fill(CGRect(x: x, y: 100, width: 40, height: 40))
            c.setFillColor(CGColor(gray: 0.1, alpha: 1)); c.fill(CGRect(x: x + 8, y: 108, width: 12, height: 12))
        }
        let start = CGRect(x: 30.0 / 320, y: 100.0 / 240, width: 40.0 / 320, height: 40.0 / 240)
        let keys = try await BoxTracker.track(in: moving, rect: start, from: 0, to: 1.8) { _ in }
        #expect(keys.count >= 15, "\(keys.count) places")
        let last = try #require(keys.last)
        let expected = (30 + last.time * 100 + 20) / 320
        #expect(abs(last.rect.midX - expected) < 0.06, "at \(last.time) the box is at \(last.rect.midX), the square at \(expected)")
        var item = EraseItem(span: TimeSpan(0, 2), rect: start)
        item.keys = keys
        #expect(abs(item.rect(at: 0.95).midX - (30 + 95 + 20) / 320.0) < 0.06)
        let task = Task { try await BoxTracker.track(in: moving, rect: start, from: 0, to: 2) { _ in } }
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
    }

    @Test func boxesMoveWithTheirClipsAndAreKeptInRange() {
        let old = StudioSequence(clips: [SequenceClip(path: "/a", duration: 4), SequenceClip(path: "/b", duration: 4)])
        var new = old
        new.move(old.clips[1].id, to: 0)
        var item = EraseItem(span: TimeSpan(1, 3), rect: CGRect(x: 0.9, y: -1, width: 0.5, height: 0))
        #expect(item.keys[0].rect == CGRect(x: 0.5, y: 0, width: 0.5, height: 0.01))
        item.place(CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.2), at: 2)
        #expect(item.keys.count == 1)                         // a box that never moved just moves
        item.keys.append(EraseKey(time: 2, rect: CGRect(x: 0.3, y: 0.1, width: 0.2, height: 0.2)))
        #expect(abs(item.rect(at: 1.5).minX - 0.2) < 1e-9)
        let moved = SequenceRemap(from: old, to: new).erases([item])
        #expect(moved.map(\.span) == [TimeSpan(5, 7)])
        #expect(moved[0].keys.map(\.time) == [5, 6])
    }
}
