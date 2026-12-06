import AppKit
import CoreImage
import Foundation

/// A label or a highlight box that shows for a stretch of the video. Times are seconds of the ORIGINAL video; places are fractions of the
/// picture from its top left, so they stay put when the picture is resized or framed.
public struct StudioAnnotation: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case text, box, stroke
        public var title: String { self == .text ? "Text" : (self == .box ? "Box" : "Drawing") }
    }

    public var id = UUID()
    public var kind: Kind
    public var span: TimeSpan
    /// The middle of the label or box.
    public var x: Double, y: Double
    public var text: String
    /// Text: letter height as a fraction of the picture's height. Box: its width as a fraction of the picture's width.
    public var size: Double
    /// A drawing: x, y, x, y… as fractions of the picture from its top left. Nil for text and boxes (and for files made before drawings).
    public var path: [Double]?

    public static let fade = 0.25

    public init(kind: Kind, span: TimeSpan, x: Double = 0.5, y: Double = 0.5, text: String = "Text", size: Double? = nil, path: [Double]? = nil) {
        self.path = path
        self.kind = kind; self.span = span
        self.x = min(max(x, 0), 1); self.y = min(max(y, 0), 1)
        self.text = text
        self.size = min(max(size ?? (kind == .text ? 0.05 : (kind == .stroke ? 0.006 : 0.25)), 0.002), 0.9)
    }

    /// 0 outside the span, easing up to 1 at its start and back down at its end.
    public func opacity(at time: Double) -> Double {
        guard span.contains(time) else { return 0 }
        let fade = min(Self.fade, span.duration / 4)
        return max(0, min(1, (time - span.start) / fade, (span.end - time) / fade))
    }
}

/// The annotations of a video, drawn once into pictures; a frame only places them.
final class StudioAnnotationScene: @unchecked Sendable {
    private struct Piece { let annotation: StudioAnnotation; let image: CIImage }
    private let pieces: [Piece]
    var isEmpty: Bool { pieces.isEmpty }

    /// `video` is the picture's size in pixels.
    init(_ annotations: [StudioAnnotation], video: CGSize) {
        pieces = annotations.compactMap { item in
            guard let image = Self.render(item, video: video) else { return nil }
            return Piece(annotation: item, image: image)
        }
    }

    /// `frame` (the video's own picture, y up) with every annotation showing at `source` seconds drawn on it.
    func draw(on frame: CIImage, atSource source: Double) -> CIImage {
        var result = frame
        for piece in pieces {
            let opacity = piece.annotation.opacity(at: source)
            guard opacity > 0.001 else { continue }
            let shown = opacity >= 0.999 ? piece.image : piece.image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(opacity))])
            result = shown.composited(over: result)
        }
        return result
    }

    private static func render(_ item: StudioAnnotation, video: CGSize) -> CIImage? {
        let centre = CGPoint(x: item.x * video.width, y: (1 - item.y) * video.height)       // y up
        switch item.kind {
        case .stroke:
            // A line drawn while recording: its path is in picture fractions; `size` is the pen's width as a fraction of the picture's width.
            guard let path = item.path, path.count >= 4 else { return nil }
            let points = stride(from: 0, to: path.count - 1, by: 2).map { CGPoint(x: path[$0] * video.width, y: (1 - path[$0 + 1]) * video.height) }
            let width = max(3, item.size * video.width)
            let box = points.dropFirst().reduce(CGRect(origin: points[0], size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }.insetBy(dx: -width * 2, dy: -width * 2)
            guard box.width < 16_000, box.height < 16_000 else { return nil }
            return bitmap(box.size) { c in
                c.translateBy(x: -box.minX, y: -box.minY)
                c.setStrokeColor(CGColor(red: 1, green: 0.23, blue: 0.19, alpha: 1)); c.setLineWidth(width); c.setLineCap(.round); c.setLineJoin(.round)
                c.addLines(between: points); c.strokePath()
            }.map { $0.transformed(by: CGAffineTransform(translationX: box.minX, y: box.minY)) }
        case .box:
            let width = max(8, item.size * video.width), height = width * 0.6
            let stroke = max(3, video.width * 0.004)
            let pad = stroke * 2
            let size = CGSize(width: width + 2 * pad, height: height + 2 * pad)
            return bitmap(size) { c in
                let box = CGRect(x: pad, y: pad, width: width, height: height)
                c.setStrokeColor(CGColor(red: 1, green: 0.82, blue: 0.1, alpha: 1)); c.setLineWidth(stroke)
                c.addPath(CGPath(roundedRect: box, cornerWidth: stroke * 2, cornerHeight: stroke * 2, transform: nil)); c.strokePath()
            }.map { $0.transformed(by: CGAffineTransform(translationX: centre.x - size.width / 2, y: centre.y - size.height / 2)) }
        case .text:
            let string = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !string.isEmpty else { return nil }
            let font = NSFont.systemFont(ofSize: max(10, item.size * video.height), weight: .semibold)
            let attributed = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: NSColor.white])
            let text = attributed.size()
            let padX = font.pointSize * 0.6, padY = font.pointSize * 0.3
            let size = CGSize(width: ceil(text.width + 2 * padX), height: ceil(text.height + 2 * padY))
            return bitmap(size) { c in
                c.setFillColor(CGColor(gray: 0, alpha: 0.72))
                c.addPath(CGPath(roundedRect: CGRect(origin: .zero, size: size), cornerWidth: font.pointSize * 0.4, cornerHeight: font.pointSize * 0.4, transform: nil)); c.fillPath()
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
                attributed.draw(at: CGPoint(x: padX, y: padY))
                NSGraphicsContext.restoreGraphicsState()
            }.map { $0.transformed(by: CGAffineTransform(translationX: centre.x - size.width / 2, y: centre.y - size.height / 2)) }
        }
    }

    private static func bitmap(_ size: CGSize, _ draw: (CGContext) -> Void) -> CIImage? {
        guard size.width >= 1, size.height >= 1, size.width < 16_000, size.height < 16_000,
              let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        draw(context)
        return context.makeImage().map { CIImage(cgImage: $0) }
    }
}
