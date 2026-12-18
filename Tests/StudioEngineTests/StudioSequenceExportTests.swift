import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import StudioEngine

/// Flat-coloured clips of chosen sizes, so which clip a frame came from can be read off its colour.
enum TestMedia {
    static func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("studio-seq-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    static func picture(_ color: (CGFloat, CGFloat, CGFloat), width: Int, height: Int, at url: URL) throws {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: color.0, green: color.1, blue: color.2, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        #expect(CGImageDestinationFinalize(destination))
    }

    /// A video of one colour: made from a picture, then copied out of the cache.
    static func video(_ color: (CGFloat, CGFloat, CGFloat), width: Int, height: Int, seconds: Double, in folder: URL) async throws -> URL {
        let png = folder.appendingPathComponent("\(UUID().uuidString).png")
        try picture(color, width: width, height: height, at: png)
        let still = AVURLAsset(url: try await StillClip.video(for: png))
        let composition = AVMutableComposition()
        let target = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!
        let source = try await still.loadTracks(withMediaType: .video)[0]
        for index in 0..<Int(seconds.rounded(.up)) {
            let length = CMTime(seconds: min(1, seconds - Double(index)), preferredTimescale: 90_000)
            try target.insertTimeRange(CMTimeRange(start: .zero, duration: length), of: source, at: CMTime(seconds: Double(index), preferredTimescale: 90_000))
        }
        let url = folder.appendingPathComponent("\(UUID().uuidString).mov")
        let export = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough)!
        export.outputURL = url
        export.outputFileType = .mov
        await export.export()
        #expect(export.status == .completed)
        return url
    }

    /// The colour in the middle (or at a fraction from the top left) of the frame at `time`.
    static func color(of url: URL, at time: Double, x: Double = 0.5, y: Double = 0.5) async throws -> (r: Int, g: Int, b: Int) {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let image = try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let px = Double(image.width) * x, py = Double(image.height) * (1 - y)
        context.draw(image, in: CGRect(x: -px, y: -py, width: Double(image.width), height: Double(image.height)))
        return (Int(bytes[0]), Int(bytes[1]), Int(bytes[2]))
    }
}

struct StudioSequenceExportTests {
    @Test func severalClipsOfDifferentSizesAndAPictureExportInOrder() async throws {
        let folder = try TestMedia.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let red = try await TestMedia.video((1, 0, 0), width: 320, height: 240, seconds: 2, in: folder)
        let green = try await TestMedia.video((0, 1, 0), width: 240, height: 320, seconds: 2, in: folder)
        let blue = folder.appendingPathComponent("blue.png")
        try TestMedia.picture((0, 0, 1), width: 640, height: 480, at: blue)
        let sequence = StudioSequence(clips: [
            SequenceClip(path: red.path, duration: 2), SequenceClip(path: green.path, duration: 2), SequenceClip(path: blue.path, kind: .image, duration: 1.5),
        ])
        var timeline = EditTimeline(sourceDuration: 2).remapped(SequenceRemap(from: StudioSequence(clips: [sequence.clips[0]]), to: sequence))
        #expect(abs(timeline.sourceDuration - 5.5) < 0.001)
        timeline.cut(TimeSpan(0.5, 1))                        // 5 seconds remain
        let out = folder.appendingPathComponent("out.mp4")
        try await StudioExporter.export(asset: AVURLAsset(url: red), sourceURL: red, timeline: timeline, to: out, format: .mp4, quality: .original, sequence: sequence) { _ in }
        let asset = AVURLAsset(url: out)
        #expect(abs(try await asset.load(.duration).seconds - 5) < 0.1)
        let size = try await asset.loadTracks(withMediaType: .video)[0].load(.naturalSize)
        #expect(size == CGSize(width: 320, height: 240))     // the first clip sets the shape
        let first = try await TestMedia.color(of: out, at: 0.7)
        #expect(first.r > 200 && first.g < 60 && first.b < 60)
        let second = try await TestMedia.color(of: out, at: 2.2)
        #expect(second.g > 200 && second.r < 60)
        let edge = try await TestMedia.color(of: out, at: 2.2, x: 0.05)
        #expect(edge.g < 40)                                  // an upright clip sits between black bars
        let third = try await TestMedia.color(of: out, at: 4.5)
        #expect(third.b > 200 && third.r < 60)
    }

    @Test func theSameEditsWithOneClipStillCopyTheOriginal() async throws {
        let folder = try TestMedia.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let red = try await TestMedia.video((1, 0, 0), width: 320, height: 240, seconds: 1, in: folder)
        let length = try await AVURLAsset(url: red).load(.duration).seconds
        let sequence = StudioSequence(clips: [SequenceClip(path: red.path, duration: length)])
        #expect(StudioComposition.isSingleSource(sequence, url: red, duration: length))
        let built = try await StudioComposition.assemble(asset: AVURLAsset(url: red), timeline: EditTimeline(sourceDuration: length), sequence: sequence)
        #expect(built.layout == nil)
    }

    @Test func aMissingClipLeavesBlackAndDoesNotStopTheExport() async throws {
        let folder = try TestMedia.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let red = try await TestMedia.video((1, 0, 0), width: 320, height: 240, seconds: 1, in: folder)
        let sequence = StudioSequence(clips: [SequenceClip(path: red.path, duration: 1), SequenceClip(path: folder.path + "/gone.mov", duration: 1)])
        var timeline = EditTimeline(sourceDuration: 2)
        timeline.split(at: 1)
        let out = folder.appendingPathComponent("out.mp4")
        try await StudioExporter.export(asset: AVURLAsset(url: red), sourceURL: red, timeline: timeline, to: out, format: .mp4, quality: .original, sequence: sequence) { _ in }
        #expect(abs(try await AVURLAsset(url: out).load(.duration).seconds - 2) < 0.1)
        let gone = try await TestMedia.color(of: out, at: 1.5)
        #expect(gone.r < 30 && gone.g < 30 && gone.b < 30)
    }
}

struct StillClipStressTests {
    /// Many pictures turned into clips, one after another and at the same time: this once crashed the whole process.
    @Test func manyPicturesCanBePreparedAtOnce() async throws {
        let folder = try TestMedia.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let pictures = try (0..<40).map { index in
            let url = folder.appendingPathComponent("\(index).png")
            try TestMedia.picture((CGFloat(index) / 40, 0.5, 0.5), width: 640 + index * 2, height: 360, at: url)
            return url
        }
        for url in pictures.prefix(20) { _ = try await StillClip.video(for: url) }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for url in pictures.suffix(20) + [pictures[39], pictures[39]] { group.addTask { _ = try await StillClip.video(for: url) } }
            try await group.waitForAll()
        }
        let made = try await StillClip.video(for: pictures[39])
        #expect(abs(try await AVURLAsset(url: made).load(.duration).seconds - 1) < 0.05)
    }
}
