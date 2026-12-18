import AVFoundation
import EditorEngine
import Foundation
import RecordingEngine

/// Reads the edited video frame by frame and writes it again at the original's own size, with sound. Used for every edited export, and the
/// place where effects (background, zoom, pointer) are drawn onto frames later. One serial queue does all the reading and writing.
final class StudioEncoder: @unchecked Sendable {
    private let reader: AVAssetReader
    private let writer: AVAssetWriter
    private let videoOutput: AVAssetReaderOutput
    private let audioOutput: AVAssetReaderOutput?
    private let videoInput: AVAssetWriterInput
    private let audioInput: AVAssetWriterInput?
    private let queue = DispatchQueue(label: "capturedeck.studio.encode")
    private let lock = NSLock()
    private var stopped = false
    private let duration: Double
    private let range: CMTimeRange?
    private let progress: @Sendable (Double) -> Void

    static func bitrate(width: Int, height: Int, frameRate: Double, quality: StudioQuality) -> Int {
        let perPixel = quality == .original ? 0.10 : 0.05
        return Int(min(max(Double(width * height) * frameRate * perPixel, 1_000_000), 40_000_000))
    }

    init(composition: AVAsset, to url: URL, container: MovieContainer, quality: StudioQuality, scale: StudioScale = .original, videoComposition framed: AVVideoComposition? = nil, audioMix: AVAudioMix? = nil, range: CMTimeRange? = nil,
         minimumRate: Double = 1, keepsPitch: Bool = true, keepsAlpha: Bool = false, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard let videoTrack = try await composition.loadTracks(withMediaType: .video).first else { throw StudioError.noVideo }
        let audioTracks = try await composition.loadTracks(withMediaType: .audio)
        duration = max(0.001, try await composition.load(.duration).seconds)
        self.progress = progress
        self.range = range

        reader = try AVAssetReader(asset: composition)
        if let range { reader.timeRange = range }
        let layout = framed.map { $0.mutableCopy() as! AVMutableVideoComposition } ?? AVMutableVideoComposition(propertiesOf: composition)
        let size = layout.renderSize
        // Pictures are single frames stretched over seconds, which would read as a very low rate and starve the encoder of bits.
        let rate = max(minimumRate, Double(try await videoTrack.load(.nominalFrameRate)))
        // A screen recording only stores a frame when something changes, so its average rate can be a few fps while it moves at 60. Read it
        // at a steady rate set by its fastest stretch, so the saved video starts at the first frame and keeps every change.
        let fastest = try await videoTrack.load(.minFrameDuration)
        let steady = fastest.isValid && fastest.seconds > 0 ? min(60, max(rate, (1 / fastest.seconds).rounded())) : rate
        layout.frameDuration = CMTime(value: 1, timescale: CMTimeScale(max(24, steady)))
        let allVideo = try await composition.loadTracks(withMediaType: .video)
        let video = AVAssetReaderVideoCompositionOutput(videoTracks: allVideo.isEmpty ? [videoTrack] : allVideo, videoSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: keepsAlpha ? kCVPixelFormatType_32BGRA : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        ])
        video.videoComposition = layout
        guard reader.canAdd(video) else { throw StudioError.failed("The edited video could not be read.") }
        reader.add(video)
        videoOutput = video

        if audioTracks.isEmpty {
            audioOutput = nil
        } else {
            let audio = AVAssetReaderAudioMixOutput(audioTracks: audioTracks, audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
            ])
            audio.audioTimePitchAlgorithm = keepsPitch ? .spectral : .varispeed       // whether sped-up speech keeps its pitch
            audio.audioMix = audioMix
            guard reader.canAdd(audio) else { throw StudioError.failed("The sound could not be read.") }
            reader.add(audio)
            audioOutput = audio
        }

        try? FileManager.default.removeItem(at: url)
        writer = try AVAssetWriter(outputURL: url, fileType: container.fileType)
        writer.shouldOptimizeForNetworkUse = true
        let saved = scale.apply(to: size)
        let width = Int(saved.width), height = Int(saved.height)          // video sizes must be even
        var settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height, AVVideoScalingModeKey: AVVideoScalingModeResizeAspect,
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: Self.bitrate(width: width, height: height, frameRate: rate, quality: quality),
                                              AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel, AVVideoMaxKeyFrameIntervalKey: Int(rate * 2),
                                              // Frames in a screen recording can be seconds apart. With reordering, the encoder would push the whole
                                              // video back by that gap and the saved file would run long.
                                              AVVideoAllowFrameReorderingKey: false],
        ]
        if keepsAlpha {
            // See-through parts are kept: HEVC with alpha, which only MOV carries.
            settings = [AVVideoCodecKey: AVVideoCodecType.hevcWithAlpha, AVVideoWidthKey: width, AVVideoHeightKey: height, AVVideoScalingModeKey: AVVideoScalingModeResizeAspect]
        }
        videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        videoInput.expectsMediaDataInRealTime = false
        guard writer.canAdd(videoInput) else { throw StudioError.failed("The video could not be written.") }
        writer.add(videoInput)
        if audioOutput != nil {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: quality == .original ? 192_000 : 128_000,
            ])
            input.expectsMediaDataInRealTime = false
            guard writer.canAdd(input) else { throw StudioError.failed("The sound could not be written.") }
            writer.add(input)
            audioInput = input
        } else {
            audioInput = nil
        }
    }

    private var isStopped: Bool { lock.withLock { stopped } }

    func cancel() {
        lock.withLock { stopped = true }
        // Cancelling the reader while another thread is reading from it crashes, so it is done on the queue that does the reading.
        queue.async { [self] in
            if reader.status == .reading { reader.cancelReading() }
        }
    }

    func run() async throws {
        // Cancelled before it began: starting a cancelled reader is not allowed. The lock keeps a cancel from landing in between.
        guard let started = lock.withLock({ stopped ? nil : reader.startReading() }) else { throw CancellationError() }
        guard started else { throw StudioError.failed(reader.error?.localizedDescription ?? "The edited video could not be read.") }
        guard writer.startWriting() else { throw StudioError.failed(writer.error?.localizedDescription ?? "The file could not be written.") }
        writer.startSession(atSourceTime: range?.start ?? .zero)
        async let video: Void = feed(videoOutput, into: videoInput, report: true)
        async let audio: Void = {
            if let audioOutput, let audioInput { await feed(audioOutput, into: audioInput, report: false) }
        }()
        _ = await (video, audio)
        if isStopped { writer.cancelWriting(); throw CancellationError() }
        guard reader.status == .completed else { writer.cancelWriting(); throw StudioError.failed(reader.error?.localizedDescription ?? "The edited video could not be read.") }
        writer.endSession(atSourceTime: range?.end ?? CMTime(seconds: duration, preferredTimescale: 90_000))        // the file ends where the edit ends
        await writer.finishWriting()
        guard writer.status == .completed else { throw StudioError.failed(writer.error?.localizedDescription ?? "The file could not be written.") }
        progress(1)
    }

    private func feed(_ output: AVAssetReaderOutput, into input: AVAssetWriterInput, report: Bool) async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            let finished = Flag()
            input.requestMediaDataWhenReady(on: queue) { [self] in
                while input.isReadyForMoreMediaData {
                    // Each frame's temporary objects are let go at once, so a long export does not grow.
                    let more = autoreleasepool { () -> Bool in
                        guard !isStopped, let sample = output.copyNextSampleBuffer() else { return false }
                        if report { progress(min(0.999, CMSampleBufferGetPresentationTimeStamp(sample).seconds / duration)) }
                        return input.append(sample)
                    }
                    if !more {
                        input.markAsFinished()
                        if finished.set() { done.resume() }
                        return
                    }
                }
            }
        }
    }

    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        /// True the first time only.
        func set() -> Bool { lock.withLock { if value { return false }; value = true; return true } }
    }
}
