import AVFoundation
import CoreImage
import EditorEngine
import Foundation

/// The background, padding, rounded corners, shadow and window bar around a video, drawn on every frame by the GPU.
/// The static layers are drawn once; a frame is only moved and blended onto them.
public enum StudioFraming {
    /// The size of the finished video for a source of `video` pixels.
    public static func outputSize(forVideo video: CGSize, style: BeautifyStyle) -> CGSize {
        style.isPlain ? video : BeautifyRenderer.stageSize(forVideo: video, style: style)
    }

    /// A video composition that draws `style` around the frames of `composition`; nil when the style adds nothing.
    /// Drawing the static layers is quick but not free, so call this off the main thread.
    public static func videoComposition(for composition: AVAsset, style: BeautifyStyle?) async throws -> AVVideoComposition? {
        guard let style, !style.isPlain else { return nil }
        guard let track = try await composition.loadTracks(withMediaType: .video).first else { throw StudioError.noVideo }
        let natural = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let shown = CGRect(origin: .zero, size: natural).applying(transform)
        let display = CGSize(width: abs(shown.width), height: abs(shown.height))
        guard let stage = BeautifyRenderer.stage(forVideo: display, style: style) else { throw StudioError.failed("The background could not be drawn.") }

        let duration = try await composition.load(.duration)
        let layout = AVMutableVideoComposition(propertiesOf: composition)
        layout.customVideoCompositorClass = StudioFrameCompositor.self
        layout.renderSize = stage.size
        let instruction = StudioFrameInstruction(timeRange: CMTimeRange(start: .zero, duration: duration), trackID: track.trackID,
                                                 scene: StudioFrameScene(stage: stage, natural: natural, transform: transform, shown: shown))
        layout.instructions = [instruction]
        return layout
    }
}

/// Everything a frame needs besides the frame itself. Made once, never changed, so any thread may read it.
final class StudioFrameScene: @unchecked Sendable {
    let size: CGSize
    let backdrop: CIImage
    let mask: CIImage
    /// Moves a source frame (y up, as Core Image sees it) to its place on the picture.
    let place: CGAffineTransform

    init(stage: BeautifyStage, natural: CGSize, transform: CGAffineTransform, shown: CGRect) {
        size = stage.size
        backdrop = CIImage(cgImage: stage.backdrop)
        mask = CIImage(cgImage: stage.mask)
        // Core Image has y pointing up and the track's transform assumes y pointing down: flip, rotate, move to the origin, flip back,
        // then slide to where the video sits on the picture (whose position is measured from the top).
        let down = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: natural.height)
        let upright = CGAffineTransform(translationX: -shown.minX, y: -shown.minY)
        let up = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: abs(shown.height))
        let slide = CGAffineTransform(translationX: stage.video.minX, y: stage.size.height - stage.video.maxY)
        place = down.concatenating(transform).concatenating(upright).concatenating(up).concatenating(slide)
    }
}

final class StudioFrameInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = false
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID = kCMPersistentTrackID_Invalid
    let scene: StudioFrameScene

    init(timeRange: CMTimeRange, trackID: CMPersistentTrackID, scene: StudioFrameScene) {
        self.timeRange = timeRange
        requiredSourceTrackIDs = [NSNumber(value: trackID)]
        self.scene = scene
    }
}

final class StudioFrameCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
    /// One context for the whole process: it owns the GPU resources, which are costly to make and are reused between frames.
    private static let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, .cacheIntermediates: false])
    private static let output = CGColorSpace(name: CGColorSpace.itur_709)!

    var sourcePixelBufferAttributes: [String: any Sendable]? {
        [kCVPixelBufferPixelFormatTypeKey as String: [kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_32BGRA],
         kCVPixelBufferMetalCompatibilityKey as String: true]
    }
    var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] {
        [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferMetalCompatibilityKey as String: true]
    }

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}
    func cancelAllPendingVideoCompositionRequests() {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        guard let instruction = request.videoCompositionInstruction as? StudioFrameInstruction,
              let id = instruction.requiredSourceTrackIDs?.first as? NSNumber,
              let source = request.sourceFrame(byTrackID: id.int32Value),
              let target = request.renderContext.newPixelBuffer() else {
            request.finish(with: NSError(domain: "CaptureDeck.Studio", code: 1, userInfo: [NSLocalizedDescriptionKey: "A frame could not be drawn."]))
            return
        }
        let scene = instruction.scene
        let frame = CIImage(cvPixelBuffer: source).transformed(by: scene.place)
        let bounds = CGRect(origin: .zero, size: scene.size)
        let blend = CIFilter(name: "CIBlendWithMask", parameters: [kCIInputImageKey: frame, kCIInputBackgroundImageKey: scene.backdrop,
                                                                   kCIInputMaskImageKey: scene.mask])
        guard let picture = blend?.outputImage?.cropped(to: bounds) else {
            request.finish(with: NSError(domain: "CaptureDeck.Studio", code: 2, userInfo: [NSLocalizedDescriptionKey: "A frame could not be drawn."]))
            return
        }
        Self.context.render(picture, to: target, bounds: bounds, colorSpace: Self.output)
        request.finish(withComposedVideoFrame: target)
    }
}
