import AVFoundation
import CoreImage
import EditorEngine
import Foundation
import Vision

/// Where a box to erase is at one moment (seconds of the source clock), as fractions of the upright picture from its top left.
public struct EraseKey: Codable, Equatable, Sendable {
    public var time: Double
    public var rect: CGRect
    public init(time: Double, rect: CGRect) { self.time = time; self.rect = rect }
}

/// Something to be taken out of the picture for a while: a logo, a watermark, a popup, a name.
public struct EraseItem: Codable, Equatable, Identifiable, Sendable {
    public enum Method: String, Codable, CaseIterable, Sendable {
        /// Painted over from what is around it.
        case fill
        /// Painted over with what was there at other moments.
        case background
        case blur, pixelate, cover
        public var title: String {
            switch self { case .fill: "Fill"; case .background: "Other moments"; case .blur: "Blur"; case .pixelate: "Pixelate"; case .cover: "Cover" }
        }
    }
    public var id = UUID()
    public var span: TimeSpan
    public var method = Method.fill
    /// At least one; more when the box moves.
    public var keys: [EraseKey]
    public var color = TextColor.black
    /// How soft the edge is, 0...1.
    public var feather = 0.3
    /// For blur and pixelate, 0...1.
    public var strength = 0.6

    public init(span: TimeSpan, rect: CGRect) {
        self.span = span
        keys = [EraseKey(time: span.start, rect: Self.tidy(rect))]
    }

    public static func tidy(_ rect: CGRect) -> CGRect {
        let w = min(max(rect.width, 0.01), 1), h = min(max(rect.height, 0.01), 1)
        return CGRect(x: min(max(rect.minX, 0), 1 - w), y: min(max(rect.minY, 0), 1 - h), width: w, height: h)
    }

    /// Where the box is at `time`, moving evenly from one marked place to the next.
    public func rect(at time: Double) -> CGRect {
        guard let first = keys.first else { return .zero }
        var before = first
        for key in keys {
            if key.time > time {
                guard key.time > before.time, time > before.time else { return before.rect }
                let p = (time - before.time) / (key.time - before.time)
                func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * p }
                return CGRect(x: mix(before.rect.minX, key.rect.minX), y: mix(before.rect.minY, key.rect.minY),
                              width: mix(before.rect.width, key.rect.width), height: mix(before.rect.height, key.rect.height))
            }
            before = key
        }
        return before.rect
    }

    /// Marks where the box is at `time`; a box that never moved just moves.
    public mutating func place(_ rect: CGRect, at time: Double) {
        let rect = Self.tidy(rect)
        if keys.count <= 1 { keys = [EraseKey(time: span.start, rect: rect)]; return }
        keys.removeAll { abs($0.time - time) < 0.15 }
        keys.append(EraseKey(time: time, rect: rect))
        keys.sort { $0.time < $1.time }
    }
}

/// The background behind the places a box covers, worked out from many moments of a file.
public struct ErasePlate: Sendable {
    /// Which part of the upright picture the image is of, as fractions from the top left.
    public var area: CGRect
    public var image: CIImage
    public init(area: CGRect, image: CIImage) { self.area = area; self.image = image }
}

enum EraseRenderer {
    /// `frame` (a raw source frame) with everything marked for `time` taken out. `upright` turns the raw frame the right way up.
    static func apply(_ items: [EraseItem], to frame: CIImage, at time: Double, upright: CGAffineTransform, display: CGSize, plates: [UUID: ErasePlate]) -> CIImage {
        var result = frame
        for item in items where item.span.contains(time) {
            let fraction = item.rect(at: time)
            let shown = CGRect(x: fraction.minX * display.width, y: (1 - fraction.maxY) * display.height, width: fraction.width * display.width, height: fraction.height * display.height)
            let hole = shown.applying(upright.inverted()).integral.intersection(result.extent)
            guard hole.width >= 2, hole.height >= 2 else { continue }
            var patch: CIImage
            switch item.method {
            case .fill: patch = fill(result, hole: hole)
            case .background:
                if let plate = plates[item.id] {
                    let area = CGRect(x: plate.area.minX * display.width, y: (1 - plate.area.maxY) * display.height,
                                      width: plate.area.width * display.width, height: plate.area.height * display.height)
                    let placed = plate.image.transformed(by: CGAffineTransform(translationX: -plate.image.extent.minX, y: -plate.image.extent.minY)
                        .concatenating(CGAffineTransform(scaleX: area.width / plate.image.extent.width, y: area.height / plate.image.extent.height))
                        .concatenating(CGAffineTransform(translationX: area.minX, y: area.minY))).transformed(by: upright.inverted())
                    patch = placed.composited(over: fill(result, hole: hole)).cropped(to: hole)
                } else { patch = fill(result, hole: hole) }
            case .blur:
                patch = result.clampedToExtent().applyingGaussianBlur(sigma: 4 + item.strength * Double(max(hole.width, hole.height)) / 3).cropped(to: hole)
            case .pixelate:
                patch = result.clampedToExtent().applyingFilter("CIPixellate", parameters: [kCIInputScaleKey: 6 + item.strength * Double(min(hole.width, hole.height)),
                                                                                            kCIInputCenterKey: CIVector(x: hole.minX, y: hole.minY)]).cropped(to: hole)
            case .cover: patch = CIImage(color: CIColor(red: item.color.red, green: item.color.green, blue: item.color.blue)).cropped(to: hole)
            }
            // The edge is softened outwards, so what is inside the box is wholly replaced.
            let soft = item.feather * Double(min(hole.width, hole.height)) * 0.08
            if soft > 0.5 {
                let mask = CIImage(color: .white).cropped(to: hole.insetBy(dx: -soft, dy: -soft)).composited(over: CIImage(color: .black))
                    .applyingGaussianBlur(sigma: soft / 2).cropped(to: result.extent)
                result = patch.clampedToExtent().cropped(to: hole.insetBy(dx: -soft * 2, dy: -soft * 2))
                    .applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: result, kCIInputMaskImageKey: mask]).cropped(to: frame.extent)
            } else {
                result = patch.composited(over: result).cropped(to: frame.extent)
            }
        }
        return result
    }

    /// What should be behind `hole`, worked out from the pixels around it: the surroundings are averaged smaller and smaller until no
    /// gap is left, then built back up, each size filling only what the finer one does not know.
    static func fill(_ image: CIImage, hole: CGRect) -> CIImage {
        let reach = max(hole.width, hole.height) * 0.75 + 8
        let area = hole.insetBy(dx: -reach, dy: -reach).intersection(image.extent).integral
        // The area with the hole made see-through, moved to the origin.
        let known = image.cropped(to: area)
        let cut = known.applyingFilter("CISourceOutCompositing", parameters: [kCIInputBackgroundImageKey: CIImage(color: .white).cropped(to: hole)])
        var levels = [cut.transformed(by: CGAffineTransform(translationX: -area.minX, y: -area.minY))]
        var size = CGSize(width: area.width, height: area.height)
        while min(size.width, size.height) > 1.5 {
            let next = CGSize(width: max(1, (size.width / 2).rounded(.up)), height: max(1, (size.height / 2).rounded(.up)))
            let smaller = levels[levels.count - 1].transformed(by: CGAffineTransform(scaleX: next.width / size.width, y: next.height / size.height), highQualityDownsample: true)
                .cropped(to: CGRect(origin: .zero, size: next))
            levels.append(smaller)
            size = next
        }
        func solid(_ image: CIImage) -> CIImage { image.unpremultiplyingAlpha().settingAlphaOne(in: image.extent) }
        var filled = solid(levels[levels.count - 1])
        for index in stride(from: levels.count - 2, through: 0, by: -1) {
            let level = levels[index], bounds = level.extent
            let up = filled.clampedToExtent().transformed(by: CGAffineTransform(scaleX: bounds.width / filled.extent.width, y: bounds.height / filled.extent.height)).cropped(to: bounds)
            filled = level.composited(over: up).cropped(to: bounds)
        }
        return filled.transformed(by: CGAffineTransform(translationX: area.minX, y: area.minY)).cropped(to: hole)
    }
}

/// Works out the clean background behind a box from many moments of the file.
public enum PlateBuilder {
    public static let samples = 24
    static let longestSide = 1280.0

    /// `covered` gives the box (fractions, top left) at a moment of the file, or nil when nothing is to be erased then.
    public static func make(from source: URL, covered: @escaping @Sendable (Double) -> CGRect?, union: CGRect) async throws -> (area: CGRect, image: CGImage) {
        let asset = AVURLAsset(url: source)
        let duration = try await asset.load(.duration).seconds
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: longestSide, height: longestSide)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 10)
        var frames: [(pixels: [UInt8], covered: CGRect?)] = []
        var box = CGRect.zero
        var width = 0, height = 0
        for index in 0..<samples {
            try Task.checkCancellation()
            let time = duration * (Double(index) + 0.5) / Double(samples)
            guard let frame = try? await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image else { continue }
            if frames.isEmpty {
                box = CGRect(x: union.minX * Double(frame.width), y: union.minY * Double(frame.height), width: union.width * Double(frame.width), height: union.height * Double(frame.height))
                    .insetBy(dx: -3, dy: -3).integral.intersection(CGRect(x: 0, y: 0, width: frame.width, height: frame.height))
                width = Int(box.width); height = Int(box.height)
                guard width >= 2, height >= 2 else { throw StudioError.failed("The box is too small.") }
            }
            guard let piece = frame.cropping(to: box) else { continue }
            var pixels = [UInt8](repeating: 0, count: width * height * 4)
            let drawn = pixels.withUnsafeMutableBytes { raw -> Bool in
                guard let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                context.draw(piece, in: CGRect(x: 0, y: 0, width: width, height: height))
                return true
            }
            guard drawn else { continue }
            let hidden = covered(time).map { rect in
                CGRect(x: rect.minX * Double(frame.width) - box.minX, y: rect.minY * Double(frame.height) - box.minY,
                       width: rect.width * Double(frame.width), height: rect.height * Double(frame.height)).insetBy(dx: -2, dy: -2)
            }
            frames.append((pixels, hidden))
        }
        guard !frames.isEmpty else { throw StudioError.failed("The video could not be read.") }
        // For each pixel, the middle value of the moments where it was not covered. Never uncovered: left see-through, to be filled.
        var result = [UInt8](repeating: 0, count: width * height * 4)
        var values = [UInt8](repeating: 0, count: samples)
        var known = 0
        for y in 0..<height {
            try Task.checkCancellation()
            for x in 0..<width {
                let point = CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5)
                let clear = frames.filter { !($0.covered?.contains(point) ?? false) }
                guard !clear.isEmpty else { continue }
                known += 1
                let at = (y * width + x) * 4
                for channel in 0..<3 {
                    var count = 0
                    for frame in clear { values[count] = frame.pixels[at + channel]; count += 1 }
                    values[0..<count].sort()
                    result[at + channel] = values[count / 2]
                }
                result[at + 3] = 255
            }
        }
        guard known > width * height / 10 else {
            throw StudioError.failed("This spot is covered all the way through the video, so there is nothing to take it from. “Fill” works here.")
        }
        guard let provider = CGDataProvider(data: Data(result) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { throw StudioError.failed("The background could not be drawn.") }
        var size = CGSize.zero
        if let track = try await asset.loadTracks(withMediaType: .video).first {
            let natural = try await track.load(.naturalSize), transform = try await track.load(.preferredTransform)
            let shown = CGRect(origin: .zero, size: natural).applying(transform)
            size = CGSize(width: abs(shown.width), height: abs(shown.height))
        }
        let scale = min(1, longestSide / max(size.width, size.height, 1))
        let full = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        return (CGRect(x: box.minX / full.width, y: box.minY / full.height, width: box.width / full.width, height: box.height / full.height), image)
    }
}

/// Follows what is inside a box from one frame to the next.
public enum BoxTracker {
    /// The box's place every tenth of a second from `start` to `end` seconds of the file, beginning at `rect` (fractions, top left).
    public static func track(in source: URL, rect: CGRect, from start: Double, to end: Double, progress: @escaping @Sendable (Double) -> Void) async throws -> [EraseKey] {
        let asset = AVURLAsset(url: source)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 960, height: 960)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 30)
        let handler = VNSequenceRequestHandler()
        var observation = VNDetectedObjectObservation(boundingBox: CGRect(x: rect.minX, y: 1 - rect.maxY, width: rect.width, height: rect.height))
        var keys = [EraseKey(time: start, rect: rect)]
        let step = 1.0 / 10
        var time = start
        while time <= end - 0.001 {
            try Task.checkCancellation()
            let frame = try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image
            let request = VNTrackObjectRequest(detectedObjectObservation: observation)
            request.trackingLevel = .accurate
            try VisionGate.perform { try handler.perform([request], on: frame) }
            guard let found = request.results?.first as? VNDetectedObjectObservation, found.confidence > 0.25 else { break }       // lost: stay where it was
            observation = found
            let box = found.boundingBox
            keys.append(EraseKey(time: time, rect: EraseItem.tidy(CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height))))
            progress(min(0.99, (time - start) / max(0.001, end - start)))
            time += step
        }
        progress(1)
        return keys
    }
}
