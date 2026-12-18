import AVFoundation
import CoreImage
import AppKit
import EditorEngine
import Foundation
import RecordingEngine

/// How the pointer is drawn over a recording that kept its pointer apart from the picture.
public struct PointerStyle: Codable, Equatable, Sendable {
    public var visible = true
    /// 1 is the size the pointer had on screen.
    public var size = 1.5
    public var clickEffect = true
    public init(visible: Bool = true, size: Double = 1.5, clickEffect: Bool = true) {
        self.visible = visible; self.size = min(max(size, 0.5), 4); self.clickEffect = clickEffect
    }
}

/// A recording's pointer and how to draw it.
public struct PointerSetup: Sendable {
    public var track: PointerTrack
    public var style: PointerStyle
    public init(track: PointerTrack, style: PointerStyle) { self.track = track; self.style = style }
    /// Whether anything is drawn.
    var draws: Bool { style.visible && !track.isEmpty }
}

/// What is drawn onto the frames of an edited video: a background and window around it, and the pointer. Done by the GPU, one blend per frame.
/// The static layers are drawn once.
public enum StudioFraming {
    /// The size of the finished video for a source of `video` pixels.
    public static func outputSize(forVideo video: CGSize, style: BeautifyStyle?) -> CGSize {
        guard let style, !style.isPlain else { return video }
        return BeautifyRenderer.stageSize(forVideo: video, style: style)
    }

    /// True when frames must be drawn on (so the original file cannot simply be copied).
    public static func changesFrames(framing: BeautifyStyle?, pointer: PointerSetup?, zoom: ZoomTrack? = nil, webcam: WebcamSetup? = nil, annotations: [StudioAnnotation] = []) -> Bool {
        !(framing?.isPlain ?? true) || (pointer?.draws ?? false) || !(zoom?.isEmpty ?? true) || (webcam?.draws ?? false) || !annotations.isEmpty
    }

    /// A video composition that draws the background and pointer onto the frames of `composition`; nil when there is nothing to draw.
    /// `mapping` turns the edited video's time into the original's, which is the time the pointer was recorded in.
    /// Drawing the static layers is quick but not free, so call this off the main thread.
    public static func videoComposition(for composition: AVAsset, style: BeautifyStyle?, pointer: PointerSetup? = nil, zoom: ZoomTrack? = nil,
                                        webcam: WebcamSetup? = nil, annotations: [StudioAnnotation] = [], mapping: TimelineMapping? = nil, layout clips: StudioLayout? = nil) async throws -> AVVideoComposition? {
        let framed = !(style?.isPlain ?? true)
        let pointer = pointer.flatMap { $0.draws ? $0 : nil }
        let zoom = zoom.flatMap { $0.isEmpty ? nil : $0 }
        let tracks = try await composition.loadTracks(withMediaType: .video)
        // In order: the videos' own track or two, the frame-ahead track of smooth slow motion, the camera.
        let videos = ((mapping?.pieces.contains { $0.overlap > 0 } ?? false) ? 2 : 1) + (clips?.aheadTrack != nil ? 1 : 0) + (clips?.maskTracks.count ?? 0)
        let camera = (webcam?.draws ?? false) && tracks.count > videos ? tracks[videos] : nil
        guard framed || pointer != nil || zoom != nil || camera != nil || !annotations.isEmpty || clips != nil else { return nil }
        guard let track = tracks.first else { throw StudioError.noVideo }
        let natural = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        var shown = CGRect(origin: .zero, size: natural).applying(transform)
        if let clips { shown = CGRect(origin: .zero, size: clips.canvas) }
        let display = CGSize(width: abs(shown.width), height: abs(shown.height))
        var stage: BeautifyStage?
        if framed, let style {
            stage = BeautifyRenderer.stage(forVideo: display, style: style)
            if stage == nil { throw StudioError.failed("The background could not be drawn.") }
        }
        let size = stage?.size ?? CGSize(width: max(2, Int(display.width) & ~1), height: max(2, Int(display.height) & ~1))

        let duration = try await composition.load(.duration)
        let layout = AVMutableVideoComposition(propertiesOf: composition)
        layout.customVideoCompositorClass = StudioFrameCompositor.self
        layout.renderSize = size
        // Frames are made at a steady rate. Left to follow the source, a picture clip or a screen where nothing changes would give one frame
        // for seconds on end, and whatever is drawn over it (a fade, moving text, a zoom, the pointer) would jump instead of moving.
        let fastest = try await track.load(.minFrameDuration)
        let rate = fastest.isValid && fastest.seconds > 0 ? (1 / fastest.seconds).rounded() : 30
        layout.sourceTrackIDForFrameTiming = kCMPersistentTrackID_Invalid
        layout.frameDuration = CMTime(value: 1, timescale: CMTimeScale(min(60, max(30, rate))))
        let mapping = mapping ?? TimelineMapping(timeline: EditTimeline(sourceDuration: duration.seconds))
        let scene = StudioFrameScene(size: size, stage: stage, natural: natural, transform: transform, shown: shown, mapping: mapping, zoom: zoom, layout: clips)
        scene.looks.start(annotations.isEmpty ? nil : StudioAnnotationScene(annotations, video: scene.picture.size), size: scene.picture.size)
        if let pointer { scene.pointer = StudioPointerScene(setup: pointer, picture: scene.picture, canvas: size) }
        if let camera, let webcam {
            scene.webcam = StudioWebcamScene(style: webcam.style, picture: scene.picture, canvas: size, camera: try await camera.load(.naturalSize))
        }
        // The camera's track is added after the videos' own, of which there are two when clips blend.
        let lanes = mapping.pieces.contains { $0.overlap > 0 } && tracks.count > 1 ? 2 : 1
        layout.instructions = [StudioFrameInstruction(timeRange: CMTimeRange(start: .zero, duration: duration), trackID: track.trackID, secondID: lanes > 1 ? tracks[1].trackID : nil,
                                                      aheadID: clips?.aheadTrack, maskIDs: clips?.maskTracks ?? [], cameraID: camera?.trackID, scene: scene)]
        return layout
    }
}

/// The pointer's picture and everything needed to place it on a frame. Made once.
final class StudioPointerScene: @unchecked Sendable {
    let track: PointerTrack
    let style: PointerStyle
    let picture: CGRect
    let canvas: CGSize
    private let cursor: CIImage
    private let hotspot: CGPoint
    private let ring: CIImage
    private let unit: CGFloat

    init(setup: PointerSetup, picture: CGRect, canvas: CGSize) {
        track = setup.track; style = setup.style; self.picture = picture; self.canvas = canvas
        unit = BeautifyRenderer.scale(forVideoWidth: picture.width)
        let k = unit * CGFloat(setup.style.size) / Self.arrowScale
        cursor = Self.makeArrow().transformed(by: CGAffineTransform(scaleX: k, y: k))
        hotspot = CGPoint(x: Self.arrowTip.x * unit * CGFloat(setup.style.size), y: (Self.arrowSize.height - Self.arrowTip.y) * unit * CGFloat(setup.style.size))
        ring = Self.makeRing()
    }

    /// The arrow is drawn at twice its size on screen (17 x 24 points), so it stays sharp when enlarged.
    private static let arrowScale: CGFloat = 2
    private static let arrowSize = CGSize(width: 18, height: 25)
    private static let arrowTip = CGPoint(x: 1.5, y: 1.5)

    private static func makeArrow() -> CIImage {
        let w = Int(arrowSize.width * arrowScale), h = Int(arrowSize.height * arrowScale)
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return CIImage.empty() }
        context.scaleBy(x: arrowScale, y: arrowScale)
        context.translateBy(x: 0, y: arrowSize.height)
        context.scaleBy(x: 1, y: -1)                                 // points measured from the top left
        let path = CGMutablePath()
        let t = arrowTip
        path.move(to: t)
        path.addLine(to: CGPoint(x: t.x, y: t.y + 17))
        path.addLine(to: CGPoint(x: t.x + 4.2, y: t.y + 13.2))
        path.addLine(to: CGPoint(x: t.x + 7, y: t.y + 19.5))
        path.addLine(to: CGPoint(x: t.x + 9.8, y: t.y + 18.3))
        path.addLine(to: CGPoint(x: t.x + 7.2, y: t.y + 12.3))
        path.addLine(to: CGPoint(x: t.x + 12, y: t.y + 12.3))
        path.closeSubpath()
        context.addPath(path)
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.setStrokeColor(CGColor(gray: 1, alpha: 1))
        context.setLineWidth(1.4)
        context.setLineJoin(.round)
        context.drawPath(using: .fillStroke)
        return context.makeImage().map { CIImage(cgImage: $0) } ?? CIImage.empty()
    }

    private static func makeRing() -> CIImage {
        let side = 128
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return CIImage.empty() }
        context.setStrokeColor(CGColor(red: 0.2, green: 0.55, blue: 1, alpha: 0.9))
        context.setLineWidth(8)
        context.strokeEllipse(in: CGRect(x: 8, y: 8, width: side - 16, height: side - 16))
        return context.makeImage().map { CIImage(cgImage: $0) } ?? CIImage.empty()
    }

    static let rippleSeconds = 0.45

    /// `frame` with the pointer (and recent click ripples) drawn on it. `source` is the time in the original video; `view` is the zoom in effect.
    /// `map` takes a point of the recording to its place on the picture (both fractions from the top left); nil means cropped away.
    func draw(on frame: CIImage, atSource source: Double, view: ZoomView, map: (Double, Double) -> CGPoint? = { CGPoint(x: $0, y: $1) }) -> CIImage {
        guard let found = track.position(at: source), let place = map(found.x, found.y) else { return frame }
        func spot(_ x: Double, _ y: Double) -> CGPoint {
            let m = view.map(x: x, y: y)
            return CGPoint(x: picture.minX + CGFloat(m.x) * picture.width, y: canvas.height - (picture.minY + CGFloat(m.y) * picture.height))
        }
        let grow = CGFloat(view.scale)                           // the pointer is magnified with the picture
        let at = spot(Double(place.x), Double(place.y))
        let arrow = cursor.transformed(by: CGAffineTransform(translationX: -hotspot.x, y: -hotspot.y).concatenating(CGAffineTransform(scaleX: grow, y: grow))
            .concatenating(CGAffineTransform(translationX: at.x, y: at.y)))
        var result = arrow.composited(over: frame)
        if style.clickEffect {
            for click in track.clicks(before: source, within: Self.rippleSeconds) {
                let progress = (source - click.time) / Self.rippleSeconds
                guard let point = map(click.x, click.y) else { continue }
                let target = spot(Double(point.x), Double(point.y))
                let scale = (0.25 + 1.0 * progress) * 56 * unit / 128 * CGFloat(style.size) * grow
                let ripple = ring.transformed(by: CGAffineTransform(translationX: -64, y: -64).concatenating(CGAffineTransform(scaleX: scale, y: scale))
                    .concatenating(CGAffineTransform(translationX: target.x, y: target.y)))
                result = ripple.composited(over: result)
            }
        }
        return result
    }
}

/// The camera bubble: where it sits, its shape and edge, made once. A camera frame is only scaled into it.
final class StudioWebcamScene: @unchecked Sendable {
    private let rect: CGRect              // y up, on the finished picture
    private let mirrored: Bool
    private let mask: CIImage
    private let edge: CIImage

    init(style: WebcamStyle, picture: CGRect, canvas: CGSize, camera: CGSize) {
        mirrored = style.mirrored
        let width = (picture.width * CGFloat(style.size)).rounded()
        let aspect = camera.height > 0 ? camera.width / camera.height : 16.0 / 9
        let height = style.shape == .circle ? width : (width / max(aspect, 0.5)).rounded()
        let margin = (picture.width * 0.03).rounded()
        let x = style.corner == .topLeft || style.corner == .bottomLeft ? picture.minX + margin : picture.maxX - margin - width
        let top = style.corner == .topLeft || style.corner == .topRight ? picture.minY + margin : picture.maxY - margin - height
        let place = CGRect(x: x, y: canvas.height - top - height, width: width, height: height)
        rect = place
        let radius = style.shape == .circle ? width / 2 : min(width, height) * 0.16
        let border = max(2, (width * 0.015).rounded())
        let path = CGPath(roundedRect: CGRect(origin: .zero, size: place.size), cornerWidth: radius, cornerHeight: radius, transform: nil)

        func image(gray: Bool, _ draw: (CGContext) -> Void) -> CIImage {
            let w = Int(canvas.width), h = Int(canvas.height)
            let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: gray ? CGColorSpaceCreateDeviceGray() : CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: gray ? CGImageAlphaInfo.none.rawValue : CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.translateBy(x: place.minX, y: place.minY)
            draw(context)
            return CIImage(cgImage: context.makeImage()!)
        }
        mask = image(gray: true) { c in
            c.setFillColor(gray: 0, alpha: 1); c.fill(CGRect(x: -place.minX, y: -place.minY, width: canvas.width, height: canvas.height))
            c.setFillColor(gray: 1, alpha: 1); c.addPath(path); c.fillPath()
        }
        edge = image(gray: false) { c in
            c.saveGState()
            c.setShadow(offset: CGSize(width: 0, height: -width * 0.02), blur: width * 0.06, color: CGColor(gray: 0, alpha: 0.45))
            c.setStrokeColor(CGColor(gray: 1, alpha: 0.95)); c.setLineWidth(border)
            c.addPath(path); c.strokePath()
            c.restoreGState()
        }
    }

    func draw(_ camera: CIImage, over picture: CIImage) -> CIImage {
        let size = camera.extent.size
        guard size.width > 0, size.height > 0 else { return picture }
        let s = max(rect.width / size.width, rect.height / size.height)
        let placed = camera.transformed(by: CGAffineTransform(translationX: -camera.extent.midX, y: -camera.extent.midY)
            .concatenating(CGAffineTransform(scaleX: mirrored ? -s : s, y: s))
            .concatenating(CGAffineTransform(translationX: rect.midX, y: rect.midY)))
        let blended = CIFilter(name: "CIBlendWithMask", parameters: [kCIInputImageKey: placed, kCIInputBackgroundImageKey: picture, kCIInputMaskImageKey: mask])?.outputImage ?? picture
        return edge.composited(over: blended)
    }
}

/// The clips' looks, read for every frame and replaced while a control is dragged, so the preview follows without being rebuilt.
public final class StudioLiveLooks: @unchecked Sendable {
    private let lock = NSLock()
    private var segments: [LookSegment]
    public init(_ segments: [LookSegment]) { self.segments = segments }
    private var labels: StudioAnnotationScene?
    private var size = CGSize.zero
    func start(_ scene: StudioAnnotationScene?, size: CGSize) { lock.withLock { labels = scene; self.size = size } }
    var annotations: StudioAnnotationScene? { lock.withLock { labels } }
    /// Swaps the labels, titles and pictures drawn over the video.
    public func setAnnotations(_ list: [StudioAnnotation]) {
        let (old, size) = lock.withLock { (labels, self.size) }
        let next = StudioAnnotationScene(list, video: size, previous: old)
        lock.withLock { labels = next }
    }
    public func set(_ segments: [LookSegment]) { lock.withLock { self.segments = segments } }
    private var erases: [EraseItem] = []
    /// Swaps what is being erased.
    public func setErases(_ list: [EraseItem]) { lock.withLock { erases = list } }
    var erasing: [EraseItem] { lock.withLock { erases } }
    func look(at time: Double) -> ClipLook { lock.withLock { segments.look(at: time) } }
}

/// Everything a frame needs besides the frame itself. Made once, never changed after it is handed over, so any thread may read it.
final class StudioFrameScene: @unchecked Sendable {
    let size: CGSize
    let backdrop: CIImage?
    let mask: CIImage?
    /// Where the video sits on the picture (top left origin), and how big it is.
    let picture: CGRect
    /// Turns a source frame into the video's own picture: upright, y up, origin at its bottom left.
    let upright: CGAffineTransform
    /// Moves the video's own picture to its place on the finished one.
    let slide: CGAffineTransform
    let mapping: TimelineMapping
    let zoom: ZoomTrack?
    var pointer: StudioPointerScene?
    var webcam: StudioWebcamScene?
    var annotations: StudioAnnotationScene? { looks.annotations }
    /// Set when the video is made of several files, or any clip is cropped, turned or put on a canvas of its own.
    private let layout: StudioLayout?
    /// What turns each clip's frames upright.
    private let uprights: [CGAffineTransform]
    private let plates: [UUID: ErasePlate]
    private lazy var people = PersonMasker(accurate: layout?.carefulMasks ?? false)
    private let peopleLock = NSLock()
    private var masker: PersonMasker { peopleLock.withLock { people } }
    private var pictureCache: [String: CIImage] = [:]
    /// The looks, which can be changed while the video plays.
    let looks: StudioLiveLooks

    init(size: CGSize, stage: BeautifyStage?, natural: CGSize, transform: CGAffineTransform, shown: CGRect, mapping: TimelineMapping, zoom: ZoomTrack?, layout: StudioLayout? = nil) {
        self.layout = layout
        uprights = layout?.items.map { Self.uprightTransform(natural: $0.natural, transform: $0.transform) } ?? []
        looks = StudioLiveLooks(layout?.looks ?? [])
        looks.setErases(layout?.erases ?? [])
        var loaded: [UUID: ErasePlate] = [:]
        for (id, file) in layout?.plates ?? [:] {
            if let image = CIImage(contentsOf: URL(fileURLWithPath: file.path)) { loaded[id] = ErasePlate(area: file.area, image: image) }
        }
        plates = loaded
        self.size = size
        self.mapping = mapping
        self.zoom = zoom
        backdrop = stage.map { CIImage(cgImage: $0.backdrop) }
        mask = stage.map { CIImage(cgImage: $0.mask) }
        picture = CGRect(origin: stage?.video.origin ?? .zero, size: CGSize(width: abs(shown.width), height: abs(shown.height)))
        upright = Self.uprightTransform(natural: natural, transform: transform)
        slide = CGAffineTransform(translationX: picture.minX, y: size.height - picture.maxY)      // the picture's position is measured from the top
    }

    /// Core Image has y pointing up and a track's transform assumes y pointing down: flip, rotate, move to the origin, flip back.
    static func uprightTransform(natural: CGSize, transform: CGAffineTransform) -> CGAffineTransform {
        let shown = CGRect(origin: .zero, size: natural).applying(transform)
        let down = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: natural.height)
        let origin = CGAffineTransform(translationX: -shown.minX, y: -shown.minY)
        let up = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: abs(shown.height))
        return down.concatenating(transform).concatenating(origin).concatenating(up)
    }

    private func item(atSource source: Double) -> Int? {
        guard let layout, !layout.items.isEmpty else { return nil }
        return layout.items.firstIndex { source < $0.span.end - 0.0005 } ?? layout.items.count - 1
    }

    /// Where the frame at `source` seconds goes.
    private func geometry(_ index: Int, atSource source: Double) -> LookGeometry {
        LookGeometry(display: layout!.items[index].display, canvas: picture.size, look: looks.look(at: source))
    }

    /// For the frame at `source` seconds: the screen recording's own time, and how a point of it maps onto the picture; nil when another
    /// clip shows.
    func recording(atSource source: Double) -> (time: Double, map: (Double, Double) -> CGPoint?)? {
        guard let layout, let index = item(atSource: source) else { return (source, { CGPoint(x: $0, y: $1) }) }
        let item = layout.items[index]
        guard let start = item.recordingStart else { return nil }
        let geometry = geometry(index, atSource: source)
        return (start + source - item.span.start, { geometry.canvasPoint(x: $0, y: $1, display: item.display) })
    }

    /// The clip's own picture for the frame at `source` seconds, on the canvas. Black where it does not reach, or with no frame at all.
    func picture(_ frame: CIImage?, atSource source: Double, buffer: CVPixelBuffer? = nil, mask: CVPixelBuffer? = nil) -> CIImage {
        guard layout != nil, let index = item(atSource: source) else { return frame?.transformed(by: upright) ?? CIImage.empty() }
        let canvas = CGRect(origin: .zero, size: picture.size)
        let black = CIImage(color: .black).cropped(to: canvas)
        guard var frame else { return black }
        let erasing = looks.erasing
        if !erasing.isEmpty {
            // Taken out of the file's own picture first, so crops, turns and colours then apply to the cleaned frame.
            frame = EraseRenderer.apply(erasing, to: frame, at: source, upright: uprights[index], display: layout!.items[index].display, plates: plates)
        }
        let look = looks.look(at: source)
        let geometry = geometry(index, atSource: source)
        let turn = uprights[index].concatenating(geometry.orient)
        var kept = look.colors.apply(to: frame.transformed(by: turn).cropped(to: geometry.cropRect))
        let original = kept
        var removed = false
        if let cutout = look.cutout, let alpha = subjectMask(cutout, buffer: buffer, ready: mask, source: source, frame: frame.extent) {
            let soft = cutout.feather > 0 ? alpha.clampedToExtent().applyingGaussianBlur(sigma: cutout.feather * Double(max(frame.extent.width, frame.extent.height)) / 400).cropped(to: frame.extent) : alpha
            let turned = soft.transformed(by: turn).cropped(to: geometry.cropRect)
            kept = kept.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: geometry.cropRect), kCIInputMaskImageKey: turned])
                .cropped(to: geometry.cropRect)
            removed = true
        }
        // Straightening turns the picture inside its window, so it is cut to the window after it is placed.
        let placed = kept.transformed(by: geometry.place).cropped(to: geometry.window.intersection(canvas))
        let behind: CIImage
        if removed, let cutout = look.cutout { behind = self.behind(cutout, original: original, crop: geometry.cropRect, canvas: canvas) }
        else { behind = Self.backdrop(look.backdrop, from: original, crop: geometry.cropRect, canvas: canvas, black: black) }
        return placed.composited(over: behind).cropped(to: canvas)
    }

    /// White where the picture is to stay, the size of the frame; nil when it cannot be told yet, and the frame shows whole.
    private func subjectMask(_ cutout: Cutout, buffer: CVPixelBuffer?, ready: CVPixelBuffer?, source: Double, frame: CGRect) -> CIImage? {
        let small: CIImage?
        if cutout.subject == .anything, let ready { small = CIImage(cvPixelBuffer: ready, options: [.colorSpace: NSNull()]) }
        else { small = buffer.flatMap { masker.mask(for: $0, key: Int((source * 240).rounded())) } }          // until the pass is done, people
        guard let small, small.extent.width > 0, small.extent.height > 0 else { return nil }
        return small.transformed(by: CGAffineTransform(scaleX: frame.width / small.extent.width, y: frame.height / small.extent.height)).cropped(to: frame)
    }

    /// What goes behind a subject whose own background was removed.
    private func behind(_ cutout: Cutout, original: CIImage, crop: CGRect, canvas: CGRect) -> CIImage {
        let clear = CIImage(color: .clear).cropped(to: canvas)
        switch cutout.behind {
        case .transparent: return clear
        case .color: return CIImage(color: CIColor(red: cutout.color.red, green: cutout.color.green, blue: cutout.color.blue)).cropped(to: canvas)
        case .blur: return Self.backdrop(CanvasBackdrop(kind: .blur), from: original, crop: crop, canvas: canvas, black: clear)
        case .image:
            guard let path = cutout.imagePath else { return CIImage(color: .black).cropped(to: canvas) }
            let loaded = peopleLock.withLock { () -> CIImage? in
                if let found = pictureCache[path] { return found }
                guard let image = CIImage(contentsOf: URL(fileURLWithPath: path), options: [.applyOrientationProperty: true]), image.extent.width > 0 else { return nil }
                pictureCache[path] = image
                return image
            }
            guard let loaded else { return CIImage(color: .black).cropped(to: canvas) }
            let scale = max(canvas.width / loaded.extent.width, canvas.height / loaded.extent.height)
            return loaded.transformed(by: CGAffineTransform(translationX: -loaded.extent.midX, y: -loaded.extent.midY)
                .concatenating(CGAffineTransform(scaleX: scale, y: scale)).concatenating(CGAffineTransform(translationX: canvas.midX, y: canvas.midY))).cropped(to: canvas)
        }
    }

    /// What shows where the picture does not reach.
    private static func backdrop(_ backdrop: CanvasBackdrop, from kept: CIImage, crop: CGRect, canvas: CGRect, black: CIImage) -> CIImage {
        switch backdrop.kind {
        case .black: return black
        case .color: return CIImage(color: CIColor(red: backdrop.red, green: backdrop.green, blue: backdrop.blue)).cropped(to: canvas)
        case .blur:
            // Blurred small and enlarged again: the same soft look for a fraction of the work.
            let small: CGFloat = 0.125
            let target = CGSize(width: canvas.width * small, height: canvas.height * small)
            let scale = max(target.width / crop.width, target.height / crop.height)
            let filled = kept.transformed(by: CGAffineTransform(translationX: -crop.midX, y: -crop.midY)
                .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                .concatenating(CGAffineTransform(translationX: target.width / 2, y: target.height / 2)))
            return filled.clampedToExtent().applyingGaussianBlur(sigma: max(target.width, target.height) / 40)
                .cropped(to: CGRect(origin: .zero, size: target))
                .transformed(by: CGAffineTransform(scaleX: 1 / small, y: 1 / small))
                .applyingFilter("CIColorControls", parameters: [kCIInputBrightnessKey: -0.08])
                .cropped(to: canvas)
        }
    }

    /// What is on screen at `time` of the edited video: one clip, or the two that are blending and how far along the blend is.
    func moment(at time: Double) -> (lane: Int, source: Double, next: (lane: Int, source: Double, progress: Double, kind: TransitionKind)?) {
        guard mapping.pieces.contains(where: { $0.overlap > 0 }) else { return (0, mapping.sourceTime(forEdited: time), nil) }
        var lane = 0, current: (lane: Int, piece: TimelinePiece)?
        for (index, piece) in mapping.pieces.enumerated() {
            if piece.overlap > 0 { lane = 1 - lane }
            if time < piece.start { break }
            if piece.overlap > 0, time < piece.start + piece.overlap, index > 0 {
                let before = mapping.pieces[index - 1]
                return (1 - lane, before.source.start + (time - before.start) * before.factor,
                        (lane, piece.source.start + (time - piece.start) * piece.factor, (time - piece.start) / piece.overlap, piece.entry?.kind ?? .dissolve))
            }
            current = (lane, piece)
        }
        guard let current else { return (0, mapping.sourceTime(forEdited: time), nil) }
        return (current.lane, min(current.piece.source.end, current.piece.source.start + (time - current.piece.start) * current.piece.factor), nil)
    }

    /// How much of the picture shows at `time`, for the fades from and to black.
    func brightness(at time: Double) -> Double {
        guard let layout, layout.fadeIn > 0 || layout.fadeOut > 0 else { return 1 }
        var value = 1.0
        let total = mapping.duration
        if layout.fadeIn > 0 { value = min(value, max(0, time / min(layout.fadeIn, total / 2))) }
        if layout.fadeOut > 0 { value = min(value, max(0, (total - time) / min(layout.fadeOut, total / 2))) }
        return value
    }

    /// How far the frame at `source` seconds is towards the next source frame, when that frame should be blended in.
    func blendToNext(atSource source: Double, time: Double) -> Double? {
        guard let step = layout?.frameStep,
              mapping.pieces.contains(where: { time >= $0.start && time < $0.end && $0.factor < 0.999 && !TimelineMapping.isHold($0) }) else { return nil }
        let into = source / step
        return into - into.rounded(.down)
    }

    /// One clip's frame as it appears on the canvas: placed, coloured, with its labels, and magnified where a zoom says so.
    func content(_ buffer: CVPixelBuffer?, atSource seconds: Double, next: (buffer: CVPixelBuffer, amount: Double)? = nil, mask: CVPixelBuffer? = nil) -> CIImage {
        var frame = buffer.map { CIImage(cvPixelBuffer: $0) }
        if let next, let now = frame, next.amount > 0.02 {
            frame = now.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: CIImage(cvPixelBuffer: next.buffer), kCIInputTimeKey: next.amount]).cropped(to: now.extent)
        }
        var upright = picture(frame, atSource: seconds, buffer: buffer, mask: mask)
        if let annotations { upright = annotations.draw(on: upright, atSource: seconds) }        // drawn on the picture, so they zoom with it
        return upright.transformed(by: zoomTransform(view(atSource: seconds)))
    }

    /// The magnification at `source` seconds of the original video.
    func view(atSource source: Double) -> ZoomView { zoom?.view(at: source) ?? .whole }

    /// Magnifies the video's own picture about the top-left of what is in view.
    func zoomTransform(_ view: ZoomView) -> CGAffineTransform {
        guard view.isZoomed else { return .identity }
        let w = picture.width, h = picture.height
        // In y-up coordinates the corner of the view nearest the bottom is at (originX * w, (1 - originY - 1/scale) * h).
        let left = CGFloat(view.originX) * w, bottom = (1 - CGFloat(view.originY) - 1 / CGFloat(view.scale)) * h
        return CGAffineTransform(translationX: -left, y: -bottom).concatenating(CGAffineTransform(scaleX: CGFloat(view.scale), y: CGFloat(view.scale)))
    }
}

extension StudioFraming {
    /// The looks a video composition made here draws with, to change them while it plays; nil when it has none.
    public static func liveLooks(of composition: AVVideoComposition?) -> StudioLiveLooks? {
        (composition?.instructions.first as? StudioFrameInstruction)?.scene.looks
    }
}

final class StudioFrameInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    /// What is drawn changes with time even while the source frame stays the same (text moving, a fade, a zoom, a blend), so every frame
    /// has to be asked for; otherwise AVFoundation reuses the last one.
    let containsTweening = true
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID = kCMPersistentTrackID_Invalid
    let scene: StudioFrameScene

    let cameraID: CMPersistentTrackID?
    /// The videos' track, and the second one that blended joins use.
    let videoIDs: [CMPersistentTrackID]
    let aheadID: CMPersistentTrackID?
    let maskIDs: [CMPersistentTrackID]

    init(timeRange: CMTimeRange, trackID: CMPersistentTrackID, secondID: CMPersistentTrackID? = nil, aheadID: CMPersistentTrackID? = nil, maskIDs: [CMPersistentTrackID] = [], cameraID: CMPersistentTrackID? = nil, scene: StudioFrameScene) {
        self.timeRange = timeRange
        self.cameraID = cameraID
        videoIDs = [trackID] + (secondID.map { [$0] } ?? [])
        self.aheadID = aheadID
        self.maskIDs = maskIDs
        requiredSourceTrackIDs = (videoIDs + maskIDs + [aheadID, cameraID].compactMap { $0 }).map { NSNumber(value: $0) }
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
              let target = request.renderContext.newPixelBuffer() else {
            request.finish(with: NSError(domain: "CaptureDeck.Studio", code: 1, userInfo: [NSLocalizedDescriptionKey: "A frame could not be drawn."]))
            return
        }
        let scene = instruction.scene
        func buffer(_ lane: Int) -> CVPixelBuffer? { instruction.videoIDs.indices.contains(lane) ? request.sourceFrame(byTrackID: instruction.videoIDs[lane]) : nil }
        // A touch later than the frame's own time, so a frame on the line between two pieces belongs to the one starting there.
        let now = request.compositionTime.seconds + 0.0001
        let moment = scene.moment(at: now)
        var source = buffer(moment.lane)
        var ahead: (buffer: CVPixelBuffer, amount: Double)?
        if moment.next == nil, let id = instruction.aheadID, let amount = scene.blendToNext(atSource: moment.source, time: now), let buffer = request.sourceFrame(byTrackID: id) {
            ahead = (buffer, amount)
        }
        func mask(_ lane: Int) -> CVPixelBuffer? { instruction.maskIDs.indices.contains(lane) ? request.sourceFrame(byTrackID: instruction.maskIDs[lane]) : nil }
        var content = scene.content(source, atSource: moment.source, next: ahead, mask: mask(moment.lane))
        var seconds = moment.source
        if let next = moment.next {
            let incoming = buffer(next.lane)
            let other = scene.content(incoming, atSource: next.source, mask: mask(next.lane))
            content = next.kind.blend(from: content, to: other, progress: next.progress, frame: CGRect(origin: .zero, size: scene.picture.size))
            // The pointer and colour space follow whichever clip is the greater part of the blend.
            if next.progress >= 0.5 { seconds = next.source; source = incoming }
        }
        let light = scene.brightness(at: request.compositionTime.seconds)
        if light < 1 {
            content = content.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: light, y: 0, z: 0, w: 0),
                                                                          "inputGVector": CIVector(x: 0, y: light, z: 0, w: 0),
                                                                          "inputBVector": CIVector(x: 0, y: 0, z: light, w: 0)])
        }
        let view = scene.view(atSource: seconds)
        let frame = content.transformed(by: scene.slide)
        let bounds = CGRect(origin: .zero, size: scene.size)
        var picture = frame
        if let backdrop = scene.backdrop, let mask = scene.mask {
            let blend = CIFilter(name: "CIBlendWithMask", parameters: [kCIInputImageKey: frame, kCIInputBackgroundImageKey: backdrop, kCIInputMaskImageKey: mask])
            guard let blended = blend?.outputImage else {
                request.finish(with: NSError(domain: "CaptureDeck.Studio", code: 2, userInfo: [NSLocalizedDescriptionKey: "A frame could not be drawn."]))
                return
            }
            picture = blended
        }
        if let webcam = scene.webcam, let id = instruction.cameraID, let cameraFrame = request.sourceFrame(byTrackID: id) {
            picture = webcam.draw(CIImage(cvPixelBuffer: cameraFrame), over: picture)
        }
        if let pointer = scene.pointer, let recording = scene.recording(atSource: seconds) {
            picture = pointer.draw(on: picture, atSource: recording.time, view: view, map: recording.map)
        }
        let space = source.flatMap { CVImageBufferGetColorSpace($0)?.takeUnretainedValue() } ?? Self.output
        Self.context.render(picture.cropped(to: bounds), to: target, bounds: bounds, colorSpace: space)
        request.finish(withComposedVideoFrame: target)
    }
}
