import AVFoundation
import CoreImage
import Foundation
import Testing
@testable import StudioEngine

private let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])

private func pixel(_ image: CIImage, _ x: Int, _ y: Int) -> [Int] {
    var bytes = [UInt8](repeating: 0, count: 4)
    context.render(image, toBitmap: &bytes, rowBytes: 4, bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
    return bytes.prefix(3).map(Int.init)
}

struct TransitionBlendTests {
    private let frame = CGRect(x: 0, y: 0, width: 100, height: 100)
    private var red: CIImage { CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: frame) }
    private var blue: CIImage { CIImage(color: CIColor(red: 0, green: 0, blue: 1)).cropped(to: frame) }

    @Test func everyTransitionStartsAsTheFirstClipAndEndsAsTheSecond() {
        for kind in TransitionKind.allCases {
            let start = kind.blend(from: red, to: blue, progress: 0, frame: frame)
            let end = kind.blend(from: red, to: blue, progress: 1, frame: frame)
            for (x, y) in [(5, 5), (50, 50), (95, 95)] {
                #expect(pixel(start, x, y)[0] > 245 && pixel(start, x, y)[2] < 10, "\(kind) start at \(x),\(y): \(pixel(start, x, y))")
                #expect(pixel(end, x, y)[2] > 245 && pixel(end, x, y)[0] < 10, "\(kind) end at \(x),\(y): \(pixel(end, x, y))")
            }
        }
    }

    @Test func halfWayLooksLikeEachKindShould() {
        let at = { (kind: TransitionKind, x: Int, y: Int) in pixel(kind.blend(from: self.red, to: self.blue, progress: 0.5, frame: self.frame), x, y) }
        let dissolve = at(.dissolve, 50, 50)
        #expect(abs(dissolve[0] - 128) < 12 && abs(dissolve[2] - 128) < 12, "\(dissolve)")
        #expect(at(.fadeBlack, 50, 50).allSatisfy { $0 < 12 })
        #expect(at(.fadeWhite, 50, 50).allSatisfy { $0 > 243 })
        // Sliding and wiping: each half of the picture is one clip.
        for (kind, newX, newY, oldX, oldY) in [(TransitionKind.slideLeft, 75, 50, 25, 50), (.slideRight, 25, 50, 75, 50), (.slideUp, 50, 25, 50, 75),
                                               (.slideDown, 50, 75, 50, 25), (.pushLeft, 75, 50, 25, 50), (.pushRight, 25, 50, 75, 50),
                                               (.wipeLeft, 75, 50, 25, 50), (.wipeRight, 25, 50, 75, 50)] {
            #expect(at(kind, newX, newY)[2] > 240, "\(kind) new side \(at(kind, newX, newY))")
            #expect(at(kind, oldX, oldY)[0] > 240, "\(kind) old side \(at(kind, oldX, oldY))")
        }
    }
}

struct TransitionTimingTests {
    private func two() -> EditTimeline {
        var timeline = EditTimeline(sourceDuration: 8)
        timeline.split(at: 4)
        return timeline
    }

    @Test func theClipsOverlapSoTheVideoGetsShorterByTheBlend() {
        var timeline = two()
        timeline.setTransition(.dissolve, duration: 1, at: 4)
        #expect(!timeline.isUnedited)
        #expect(abs(timeline.editedDuration - 7) < 0.001)
        let pieces = timeline.mapping.pieces
        #expect(pieces.count == 2 && pieces[1].start == 3 && pieces[1].overlap == 1)
        #expect(timeline.mapping.editedTime(forSource: 4.5) == 3.5)
        timeline.setTransition(nil, at: 4)
        #expect(timeline.editedDuration == 8 && timeline.isUnedited)
    }

    @Test func aBlendNeverTakesMoreThanHalfAClipAndOnlyGoesWhereClipsMeet() {
        var timeline = EditTimeline(sourceDuration: 8)
        timeline.split(at: 7.2)
        timeline.setTransition(.zoom, duration: 3, at: 7.2)
        #expect(abs(timeline.editedDuration - 7.6) < 0.001)          // half of the 0.8 s clip
        timeline.setTransition(.zoom, at: 3)                          // not a join
        #expect(timeline.transitions.count == 1)
    }

    @Test func speedAndCutsAreAllowedForAndEveryJoinCanHaveOne() {
        var timeline = two()
        timeline.cut(TimeSpan(2, 3))
        timeline.setSpeed(2, over: TimeSpan(4, 8))
        #expect(timeline.joins == [3, 4])
        timeline.setTransitions(.pushLeft, duration: 0.5)
        #expect(timeline.transitions.map(\.at) == [3, 4])
        #expect(abs(timeline.editedDuration - (5 - 1)) < 0.001)
    }

    @Test func aTransitionMovesWithItsClipAndGoesWhenTheClipIsFirst() {
        let old = StudioSequence(clips: [SequenceClip(path: "/a", duration: 4), SequenceClip(path: "/b", duration: 4), SequenceClip(path: "/c", duration: 4)])
        var timeline = EditTimeline(sourceDuration: 4).remapped(SequenceRemap(from: StudioSequence(clips: [old.clips[0]]), to: old))
        timeline.setTransition(.wipeLeft, at: 8)
        var new = old
        new.move(old.clips[2].id, to: 1)
        #expect(timeline.remapped(SequenceRemap(from: old, to: new)).transitions.map(\.at) == [4])
        new = old; new.move(old.clips[2].id, to: 0)
        #expect(timeline.remapped(SequenceRemap(from: old, to: new)).transitions.isEmpty)
    }
}

struct TransitionExportTests {
    private func clips(in folder: URL) async throws -> (URL, StudioSequence) {
        let red = try await TestMedia.video((1, 0, 0), width: 320, height: 240, seconds: 2, in: folder)
        let blue = try await TestMedia.video((0, 0, 1), width: 320, height: 240, seconds: 2, in: folder)
        return (red, StudioSequence(clips: [SequenceClip(path: red.path, duration: 2), SequenceClip(path: blue.path, duration: 2)]))
    }

    private func timeline(_ sequence: StudioSequence) -> EditTimeline {
        EditTimeline(sourceDuration: 2).remapped(SequenceRemap(from: StudioSequence(clips: [sequence.clips[0]]), to: sequence))
    }

    @Test func aDissolveBetweenTwoFilesShowsBothInTheMiddle() async throws {
        let folder = try TestMedia.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (red, sequence) = try await clips(in: folder)
        var edit = timeline(sequence)
        edit.setTransition(.dissolve, duration: 1, at: 2)
        let out = folder.appendingPathComponent("out.mp4")
        try await StudioExporter.export(asset: AVURLAsset(url: red), sourceURL: red, timeline: edit, to: out, format: .mp4, quality: .original, sequence: sequence) { _ in }
        #expect(abs(try await AVURLAsset(url: out).load(.duration).seconds - 3) < 0.1)
        let before = try await TestMedia.color(of: out, at: 0.5), middle = try await TestMedia.color(of: out, at: 1.5), after = try await TestMedia.color(of: out, at: 2.5)
        #expect(before.r > 200 && before.b < 60, "\(before)")
        #expect(after.b > 200 && after.r < 60, "\(after)")
        #expect((60...200).contains(middle.r) && (60...200).contains(middle.b), "\(middle)")
    }

    @Test func thePictureFadesFromAndToBlack() async throws {
        let folder = try TestMedia.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        var (red, sequence) = try await clips(in: folder)
        sequence.fadeIn = 1; sequence.fadeOut = 1
        let out = folder.appendingPathComponent("out.mp4")
        try await StudioExporter.export(asset: AVURLAsset(url: red), sourceURL: red, timeline: timeline(sequence), to: out, format: .mp4, quality: .original, sequence: sequence) { _ in }
        let start = try await TestMedia.color(of: out, at: 0.02), mid = try await TestMedia.color(of: out, at: 1.5), end = try await TestMedia.color(of: out, at: 3.97)
        #expect(start.r < 40, "\(start)")
        #expect(mid.r > 200, "\(mid)")
        #expect(end.b < 50, "\(end)")
    }

    @Test func theSoundCrossFadesWithoutGettingLouderOrBreaking() async throws {
        let folder = try TestMedia.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let tone = try makeTone(seconds: 3)
        let picture = try await TestMedia.video((1, 0, 0), width: 320, height: 240, seconds: 3, in: folder)
        let composition = AVMutableComposition()
        let video = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!
        let audio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)!
        let range = CMTimeRange(start: .zero, duration: CMTime(seconds: 3, preferredTimescale: 600))
        try await video.insertTimeRange(range, of: AVURLAsset(url: picture).loadTracks(withMediaType: .video)[0], at: .zero)
        try await audio.insertTimeRange(range, of: AVURLAsset(url: tone).loadTracks(withMediaType: .audio)[0], at: .zero)
        let noisy = folder.appendingPathComponent("noisy.mov")
        let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality)!
        session.outputURL = noisy; session.outputFileType = .mov
        await session.export()
        var edit = EditTimeline(sourceDuration: 3)
        edit.split(at: 1.5)
        edit.setTransition(.dissolve, duration: 1, at: 1.5)
        let out = folder.appendingPathComponent("out.mp4")
        try await StudioExporter.export(asset: AVURLAsset(url: noisy), sourceURL: noisy, timeline: edit, to: out, format: .mp4, quality: .original) { _ in }
        let asset = AVURLAsset(url: out)
        let seconds = try await asset.load(.duration).seconds
        #expect(abs(seconds - 2.25) < 0.1)          // the blend is held to half of each 1.5 s clip
        #expect(try await asset.loadTracks(withMediaType: .audio).count == 1)
        let steady = try await loudness(asset, from: 0.1, to: 0.4)
        for window in [(0.6, 0.8), (0.9, 1.1), (1.2, 1.4), (1.7, 2.1)] {
            let level = try await loudness(asset, from: window.0, to: window.1)
            #expect(level > steady * 0.6 && level < steady * 1.45, "\(window): \(level) against \(steady)")
        }
    }
}

struct ClipColorTests {
    private let frame = CGRect(x: 0, y: 0, width: 64, height: 64)
    private var base: CIImage { CIImage(color: CIColor(red: 0.6, green: 0.4, blue: 0.2)).cropped(to: frame) }

    @Test func untouchedColoursAreTheSameImage() {
        let image = base
        #expect(ClipColors().apply(to: image) === image)
        var c = ClipColors(); c.strength = 0.3
        #expect(c.isNeutral)
    }

    @Test func eachControlChangesWhatItSays() {
        func render(_ change: (inout ClipColors) -> Void) -> [Int] { var c = ClipColors(); change(&c); return pixel(c.apply(to: base), 32, 32) }
        let plain = pixel(base, 32, 32)
        #expect(render { $0.exposure = 0.5 }[0] > plain[0] + 30)
        #expect(render { $0.brightness = -0.5 }[0] < plain[0] - 20)
        let grey = render { $0.saturation = -1 }
        #expect(abs(grey[0] - grey[1]) < 4 && abs(grey[1] - grey[2]) < 4, "\(grey)")
        #expect(render { $0.temperature = 1 }[2] < plain[2] || render { $0.temperature = 1 }[0] > plain[0])
        #expect(render { $0.temperature = -1 }[2] > plain[2], "cooler has more blue")
        let mono = render { $0.filter = .mono }
        #expect(abs(mono[0] - mono[2]) < 4)
        let half = render { $0.filter = .mono; $0.strength = 0.5 }
        #expect(half[0] - half[2] > 20 && half[0] - half[2] < plain[0] - plain[2] - 20, "\(half)")
    }

    @Test func everythingAtOnceKeepsThePictureItsSize() {
        var c = ClipColors()
        c.exposure = 0.2; c.brightness = 0.2; c.contrast = 0.2; c.saturation = 0.2; c.vibrance = 0.2; c.temperature = 0.2; c.tint = 0.2
        c.highlights = -0.5; c.shadows = 0.5; c.vignette = 0.5; c.sharpen = 0.5; c.blur = 0.3
        for filter in ColorFilter.allCases { c.filter = filter; #expect(c.apply(to: base).extent == frame, "\(filter)") }
    }

    @Test func theFullStackIsFastEnoughForSmoothPlayback() {
        var c = ClipColors()
        c.exposure = 0.2; c.contrast = 0.2; c.saturation = 0.2; c.temperature = 0.2; c.highlights = -0.5; c.shadows = 0.5
        c.vignette = 0.5; c.sharpen = 0.5; c.blur = 0.2; c.filter = .vivid; c.vibrance = 0.3
        let big = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let source = CIImage(color: CIColor(red: 0.5, green: 0.4, blue: 0.3)).cropped(to: big)
        var target: CVPixelBuffer?
        CVPixelBufferCreate(nil, 1920, 1080, kCVPixelFormatType_32BGRA, [kCVPixelBufferMetalCompatibilityKey: true, kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &target)
        context.render(c.apply(to: source), to: target!)          // the first frame pays for setting up
        let start = Date()
        for index in 0..<30 {
            let moving = source.transformed(by: CGAffineTransform(translationX: CGFloat(index), y: 0)).cropped(to: big)
            context.render(c.apply(to: moving), to: target!)
        }
        let each = Date().timeIntervalSince(start) / 30 * 1000
        print("full colour stack at 1080p: \(String(format: "%.1f", each)) ms a frame")
        #expect(each < 16)
    }
}

struct SpeedMotionTests {
    /// A video whose brightness steps up by a fixed amount each frame, 10 frames a second.
    private func steps(in folder: URL) async throws -> URL {
        let url = folder.appendingPathComponent("steps.mp4")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 160, AVVideoHeightKey: 120,
            AVVideoCompressionPropertiesKey: [AVVideoMaxKeyFrameIntervalKey: 1, AVVideoAverageBitRateKey: 2_000_000, AVVideoAllowFrameReorderingKey: false]])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 160, kCVPixelBufferHeightKey as String: 120])
        writer.add(input); writer.startWriting(); writer.startSession(atSourceTime: .zero)
        for index in 0..<20 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
            CVPixelBufferLockBaseAddress(buffer!, [])
            memset(CVPixelBufferGetBaseAddress(buffer!), Int32(index * 12), CVPixelBufferGetDataSize(buffer!))
            CVPixelBufferUnlockBaseAddress(buffer!, [])
            adaptor.append(buffer!, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: 10))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: 20, timescale: 10))
        await writer.finishWriting()
        return url
    }

    private func levels(smooth: Bool, in folder: URL) async throws -> [Int] {
        let source = try await steps(in: folder.appendingPathComponent(smooth ? "a" : "b"))
        var sequence = StudioSequence(clips: [SequenceClip(path: source.path, duration: 2)])
        sequence.smoothSlowMotion = smooth
        var edit = EditTimeline(sourceDuration: 2)
        edit.setSpeed(0.25, over: TimeSpan(0, 2))
        let out = folder.appendingPathComponent("\(smooth).mp4")
        try await StudioExporter.export(asset: AVURLAsset(url: source), sourceURL: source, timeline: edit, to: out, format: .mp4, quality: .original, sequence: sequence) { _ in }
        #expect(abs(try await AVURLAsset(url: out).load(.duration).seconds - 8) < 0.2)
        var result: [Int] = []
        for index in 0..<16 { result.append(try await TestMedia.color(of: out, at: 2 + Double(index) * 0.05).g) }
        return result
    }

    @Test func slowMotionBlendsBetweenFramesInsteadOfHoldingThem() async throws {
        let folder = try TestMedia.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["a", "b"] { try FileManager.default.createDirectory(at: folder.appendingPathComponent(name), withIntermediateDirectories: true) }
        let held = try await levels(smooth: false, in: folder), blended = try await levels(smooth: true, in: folder)
        // Over 0.8 s of the slowed video two source frames go by: held they give about 2 or 3 levels, blended many more.
        #expect(Set(held).count <= 4, "\(held)")
        #expect(Set(blended).count >= 8, "\(blended)")
        #expect(zip(blended, blended.dropFirst()).allSatisfy { $1 >= $0 - 3 }, "\(blended)")
    }

    @Test func pitchChoiceIsUsedForTheExportedSound() async throws {
        let folder = try TestMedia.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let tone = try makeTone(seconds: 2)
        let picture = try await TestMedia.video((1, 0, 0), width: 160, height: 120, seconds: 2, in: folder)
        let composition = AVMutableComposition()
        let video = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!
        let audio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)!
        let range = CMTimeRange(start: .zero, duration: CMTime(seconds: 2, preferredTimescale: 600))
        try await video.insertTimeRange(range, of: AVURLAsset(url: picture).loadTracks(withMediaType: .video)[0], at: .zero)
        try await audio.insertTimeRange(range, of: AVURLAsset(url: tone).loadTracks(withMediaType: .audio)[0], at: .zero)
        let source = folder.appendingPathComponent("tone.mov")
        let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality)!
        session.outputURL = source; session.outputFileType = .mov
        await session.export()
        /// Zero crossings a second: twice the pitch in hertz.
        func pitch(_ url: URL) async throws -> Double {
            let asset = AVURLAsset(url: url)
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: try await asset.loadTracks(withMediaType: .audio)[0], outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false, AVNumberOfChannelsKey: 1, AVSampleRateKey: 44_100])
            reader.add(output); reader.startReading()
            var samples: [Int16] = []
            while let buffer = output.copyNextSampleBuffer(), let block = CMSampleBufferGetDataBuffer(buffer) {
                var data = [Int16](repeating: 0, count: CMBlockBufferGetDataLength(block) / 2)
                data.withUnsafeMutableBytes { _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }
                samples += data
            }
            let middle = samples.dropFirst(samples.count / 4).prefix(samples.count / 2)
            var crossings = 0
            for (a, b) in zip(middle, middle.dropFirst()) where (a < 0) != (b < 0) { crossings += 1 }
            return Double(crossings) / (Double(middle.count) / 44_100) / 2
        }
        var edit = EditTimeline(sourceDuration: 2)
        edit.setSpeed(2, over: TimeSpan(0, 2))
        var sequence = StudioSequence(clips: [SequenceClip(path: source.path, duration: 2)])
        for (keeps, expected) in [(true, 440.0), (false, 880.0)] {
            sequence.keepsPitch = keeps
            let out = folder.appendingPathComponent("\(keeps).mp4")
            try await StudioExporter.export(asset: AVURLAsset(url: source), sourceURL: source, timeline: edit, to: out, format: .mp4, quality: .original, sequence: sequence) { _ in }
            let heard = try await pitch(out)
            #expect(abs(heard - expected) < expected * 0.1, "keeps \(keeps): \(heard) Hz")
        }
    }
}

struct StillSourceMotionTests {
    /// Fades and animations over a source that does not change (a picture, or a screen where nothing happens) still move smoothly.
    @Test func aFadeOverAStillPictureIsSmooth() async throws {
        let folder = try TestMedia.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let png = folder.appendingPathComponent("white.png")
        try TestMedia.picture((1, 1, 1), width: 320, height: 240, at: png)
        let still = try await StillClip.video(for: png)
        var sequence = StudioSequence(clips: [SequenceClip(path: png.path, kind: .image, duration: 4)])
        sequence.fadeIn = 3
        let out = folder.appendingPathComponent("out.mp4")
        try await StudioExporter.export(asset: AVURLAsset(url: still), sourceURL: still, timeline: EditTimeline(sourceDuration: 4), to: out, format: .mp4, quality: .original, sequence: sequence) { _ in }
        var levels: [Int] = []
        for index in 1...8 { levels.append(try await TestMedia.color(of: out, at: Double(index) * 0.23).g) }          // the fade is held to half the clip
        #expect(Set(levels).count == 8, "\(levels)")
        #expect(zip(levels, levels.dropFirst()).allSatisfy { $1 > $0 }, "\(levels)")
    }
}
