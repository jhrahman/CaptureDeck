import AVFoundation
import CoreImage
import EditorEngine
import Foundation
import Vision

/// Removing a clip's background: what is kept, and what goes behind it.
public struct Cutout: Codable, Equatable, Sendable {
    public enum Subject: String, Codable, CaseIterable, Sendable {
        /// People, found on every frame as the video plays.
        case people
        /// Whatever stands out (a product, a pet). Found once beforehand, needs macOS 14.
        case anything
        public var title: String { self == .people ? "People" : "Any subject" }
    }
    public enum Behind: String, Codable, CaseIterable, Sendable {
        case transparent, color, blur, image
        public var title: String {
            switch self { case .transparent: "Transparent"; case .color: "Colour"; case .blur: "Blurred"; case .image: "Picture" }
        }
    }
    public var subject = Subject.people
    public var behind = Behind.color
    public var color = TextColor(0.1, 0.1, 0.12)
    public var imagePath: String?
    /// How soft the edge is, 0...1.
    public var feather = 0.25

    public init() {}

    public static var anythingIsAvailable: Bool { if #available(macOS 14, *) { true } else { false } }
}

/// Finds people in a frame. One per frame drawing, so the request is set up once; the last few masks are kept for redraws.
final class PersonMasker: @unchecked Sendable {
    private let lock = NSLock()
    private let request = VNGeneratePersonSegmentationRequest()
    private var recent: [(key: Int, mask: CIImage)] = []

    init(accurate: Bool) {
        request.qualityLevel = accurate ? .accurate : .balanced
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
    }

    /// White where people are, at the mask's own (small) size; nil when Vision fails.
    func mask(for buffer: CVPixelBuffer, key: Int) -> CIImage? {
        lock.lock()
        defer { lock.unlock() }
        if let found = recent.first(where: { $0.key == key }) { return found.mask }
        let handler = VNImageRequestHandler(cvPixelBuffer: buffer, options: [:])
        do { try VisionGate.perform { try handler.perform([request]) } } catch { return recent.last?.mask }
        guard let result = request.results?.first?.pixelBuffer else { return recent.last?.mask }
        // Vision reuses its buffer, so the mask is copied out.
        let live = CIImage(cvPixelBuffer: result)
        let context = SharedCoreImage.context
        guard let copy = context.createCGImage(live, from: live.extent, format: .L8, colorSpace: CGColorSpaceCreateDeviceGray()) else { return recent.last?.mask }
        // Vision is often only half sure of a patch, which would show as a ghost. Doubtful values are pushed out or in, keeping a soft
        // step between them for the edge.
        let steep: CGFloat = 4
        let mask = CIImage(cgImage: copy, options: [.colorSpace: NSNull()])
            .applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: steep, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: steep, z: 0, w: 0),
                                                          "inputBVector": CIVector(x: 0, y: 0, z: steep, w: 0),
                                                          "inputBiasVector": CIVector(x: (1 - steep) / 2, y: (1 - steep) / 2, z: (1 - steep) / 2, w: 0)])
            .applyingFilter("CIColorClamp")
        recent.append((key, mask))
        if recent.count > 4 { recent.removeFirst() }
        return mask
    }
}

/// Makes the mask video of a file's main subject: every frame looked at once, small and grey, so playing it back costs very little.
public enum SubjectMaskPass {
    /// The long side of the mask, in pixels.
    static let longestSide = 384.0

    public static func make(from source: URL, to destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard #available(macOS 14, *) else { throw StudioError.failed("Finding any subject needs macOS 14 or later. “People” works on this Mac.") }
        let asset = AVURLAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw StudioError.noVideo }
        let natural = try await track.load(.naturalSize)
        let duration = try await asset.load(.duration).seconds
        let scale = min(1, longestSide / max(natural.width, natural.height))
        let width = max(16, Int(natural.width * scale) & ~1), height = max(16, Int(natural.height * scale) & ~1)

        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw StudioError.failed("The video could not be read.") }
        reader.add(output)

        let partial = destination.deletingLastPathComponent().appendingPathComponent("\(UUID().uuidString).mp4")
        try? FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: partial) }
        let writer = try AVAssetWriter(outputURL: partial, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 1_500_000, AVVideoAllowFrameReorderingKey: false],
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        guard reader.startReading(), writer.startWriting() else { throw StudioError.failed("The video could not be read.") }
        var started = false
        var last = CMTime.zero
        while let sample = output.copyNextSampleBuffer() {
            if Task.isCancelled { reader.cancelReading(); writer.cancelWriting(); throw CancellationError() }
            guard let frame = CMSampleBufferGetImageBuffer(sample) else { continue }
            let time = CMSampleBufferGetPresentationTimeStamp(sample)
            if !started { writer.startSession(atSourceTime: .zero); started = true }
            while !input.isReadyForMoreMediaData, writer.status == .writing { try await Task.sleep(nanoseconds: 2_000_000) }
            guard writer.status == .writing else { throw StudioError.failed("The mask could not be written.") }
            try autoreleasepool {
                let request = VNGenerateForegroundInstanceMaskRequest()
                let handler = VNImageRequestHandler(cvPixelBuffer: frame, options: [:])
                try VisionGate.perform { try handler.perform([request]) }
                var mask = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
                if let found = request.results?.first, !found.allInstances.isEmpty,
                   let buffer = try? found.generateScaledMaskForImage(forInstances: found.allInstances, from: handler) {
                    let image = CIImage(cvPixelBuffer: buffer)
                    mask = image.transformed(by: CGAffineTransform(scaleX: CGFloat(width) / image.extent.width, y: CGFloat(height) / image.extent.height)).composited(over: mask)
                }
                var target: CVPixelBuffer?
                guard let pool = adaptor.pixelBufferPool else { throw StudioError.failed("The mask could not be written.") }
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &target)
                guard let target else { throw StudioError.failed("The mask could not be written.") }
                SharedCoreImage.context.render(mask, to: target, bounds: CGRect(x: 0, y: 0, width: width, height: height), colorSpace: nil)
                guard adaptor.append(target, withPresentationTime: time) else { throw StudioError.failed("The mask could not be written.") }
            }
            last = time
            progress(min(0.99, time.seconds / max(duration, 0.001)))
        }
        guard reader.status == .completed, started else { writer.cancelWriting(); throw StudioError.failed("The video could not be read to the end.") }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTimeMaximum(CMTime(seconds: duration, preferredTimescale: 90_000), last))
        await writer.finishWriting()
        guard writer.status == .completed else { throw StudioError.failed("The mask could not be written.") }
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: partial, to: destination)
        progress(1)
    }
}
