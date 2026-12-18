import AppKit
import CoreImage
import Foundation
import ImageIO

/// A label or a highlight box that shows for a stretch of the video. Times are seconds of the ORIGINAL video; places are fractions of the
/// picture from its top left, so they stay put when the picture is resized or framed.
/// Red, green, blue 0...1.
public struct TextColor: Codable, Equatable, Hashable, Sendable {
    public var red: Double, green: Double, blue: Double
    public init(_ red: Double, _ green: Double, _ blue: Double) { (self.red, self.green, self.blue) = (red, green, blue) }
    public static let white = TextColor(1, 1, 1), black = TextColor(0, 0, 0), yellow = TextColor(1, 0.82, 0.1)
    var cg: CGColor { CGColor(srgbRed: red, green: green, blue: blue, alpha: 1) }
}

/// How a piece of text looks. The defaults give the white-on-dark label that text always had.
public struct TextStyle: Codable, Equatable, Hashable, Sendable {
    public enum Alignment: String, Codable, CaseIterable, Sendable { case left, center, right }
    /// A font family installed on the Mac; nil is the system font.
    public var family: String?
    public var bold = true
    public var italic = false
    public var color = TextColor.white
    /// The panel behind the text; 0 opacity is none.
    public var backColor = TextColor.black
    public var backOpacity = 0.72
    /// Outline width as a fraction of the letter height; 0 is none.
    public var outline = 0.0
    public var outlineColor = TextColor.black
    public var shadow = false
    public var alignment = Alignment.center
    public var lineSpacing = 1.0

    public init() {}

    private enum CodingKeys: String, CodingKey { case family, bold, italic, color, backColor, backOpacity, outline, outlineColor, shadow, alignment, lineSpacing }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        family = try c.decodeIfPresent(String.self, forKey: .family)
        bold = try c.decodeIfPresent(Bool.self, forKey: .bold) ?? true
        italic = try c.decodeIfPresent(Bool.self, forKey: .italic) ?? false
        color = try c.decodeIfPresent(TextColor.self, forKey: .color) ?? .white
        backColor = try c.decodeIfPresent(TextColor.self, forKey: .backColor) ?? .black
        backOpacity = try c.decodeIfPresent(Double.self, forKey: .backOpacity) ?? 0.72
        outline = try c.decodeIfPresent(Double.self, forKey: .outline) ?? 0
        outlineColor = try c.decodeIfPresent(TextColor.self, forKey: .outlineColor) ?? .black
        shadow = try c.decodeIfPresent(Bool.self, forKey: .shadow) ?? false
        alignment = try c.decodeIfPresent(Alignment.self, forKey: .alignment) ?? .center
        lineSpacing = try c.decodeIfPresent(Double.self, forKey: .lineSpacing) ?? 1
    }

    func font(size: CGFloat) -> NSFont {
        let weight: NSFont.Weight = bold ? .bold : .regular
        var font = NSFont.systemFont(ofSize: size, weight: weight)
        if let family {
            let traits: NSFontTraitMask = bold ? .boldFontMask : .unboldFontMask
            font = NSFontManager.shared.font(withFamily: family, traits: traits, weight: bold ? 9 : 5, size: size) ?? font
        }
        if italic { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
        return font
    }
}

/// Ready-made titles.
public enum TextPreset: String, CaseIterable, Sendable {
    case label, title, subtitle, lowerThird, callout, bigCaption
    public var title: String {
        switch self {
        case .label: "Label"
        case .title: "Title"
        case .subtitle: "Subtitle"
        case .lowerThird: "Lower third"
        case .callout: "Callout"
        case .bigCaption: "Big caption"
        }
    }
    public var sample: String { self == .lowerThird ? "Name\nRole" : title }

    /// The look, size (letter height as a fraction of the picture) and place.
    public var layout: (style: TextStyle, size: Double, x: Double, y: Double, animation: TextAnimation) {
        var style = TextStyle()
        switch self {
        case .label: return (style, 0.05, 0.5, 0.5, .fade)
        case .title: style.backOpacity = 0; style.shadow = true; return (style, 0.11, 0.5, 0.45, .pop)
        case .subtitle: style.bold = false; style.backOpacity = 0; style.shadow = true; return (style, 0.055, 0.5, 0.6, .fade)
        case .lowerThird: style.alignment = .left; style.backColor = TextColor(0.11, 0.42, 0.55); style.backOpacity = 0.92; return (style, 0.045, 0.2, 0.82, .slideRight)
        case .callout: style.color = .black; style.backColor = .yellow; style.backOpacity = 1; return (style, 0.045, 0.5, 0.2, .pop)
        case .bigCaption: style.backOpacity = 0; style.outline = 0.08; return (style, 0.08, 0.5, 0.85, .fade)
        }
    }
}

/// How something comes onto the picture, or leaves it.
public enum TextAnimation: String, Codable, CaseIterable, Sendable {
    case none, fade, slideUp, slideDown, slideLeft, slideRight, pop, blur, typewriter
    public var title: String {
        switch self {
        case .none: "None"
        case .fade: "Fade"
        case .slideUp: "Slide up"
        case .slideDown: "Slide down"
        case .slideLeft: "Slide left"
        case .slideRight: "Slide right"
        case .pop: "Pop"
        case .blur: "Blur"
        case .typewriter: "Typewriter"
        }
    }
}

public struct StudioAnnotation: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case text, box, stroke, image
        public var title: String { self == .text ? "Text" : (self == .box ? "Box" : (self == .image ? "Picture" : "Drawing")) }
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
    /// Text only; nil is the plain label.
    public var style: TextStyle?
    /// Nil fades, as labels always have.
    public var animationIn: TextAnimation?, animationOut: TextAnimation?
    public var animationSeconds: Double?
    /// A picture laid over the video (a logo, a sticker), and how see-through it is.
    public var imagePath: String?
    public var opacityLevel: Double?

    public static let fade = 0.25

    public init(kind: Kind, span: TimeSpan, x: Double = 0.5, y: Double = 0.5, text: String = "Text", size: Double? = nil, path: [Double]? = nil) {
        self.path = path
        self.kind = kind; self.span = span
        self.x = min(max(x, 0), 1); self.y = min(max(y, 0), 1)
        self.text = text
        self.size = min(max(size ?? (kind == .text ? 0.05 : (kind == .stroke ? 0.006 : (kind == .image ? 0.2 : 0.25))), 0.002), 0.9)
    }

    /// How far in (1 is fully there) the thing is at `time`, coming and going. Nil when it is not on screen.
    public func presence(at time: Double) -> (entering: Double, leaving: Double)? {
        guard span.contains(time) else { return nil }
        let length = min(animationSeconds ?? (animationIn == nil && animationOut == nil ? Self.fade : 0.4), span.duration / 2)
        guard length > 0 else { return (1, 1) }
        return (max(0, min(1, (time - span.start) / length)), max(0, min(1, (span.end - time) / length)))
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
    struct Piece { let annotation: StudioAnnotation; let image: CIImage }
    private let pieces: [Piece]
    var isEmpty: Bool { pieces.isEmpty }

    /// `video` is the picture's size in pixels. Pictures already drawn in `previous` are used again, so moving a label does not redraw it.
    init(_ annotations: [StudioAnnotation], video: CGSize, previous: StudioAnnotationScene? = nil) {
        var made: [String: CIImage] = previous?.drawn ?? [:]
        var keep: [String: CIImage] = [:]
        pieces = annotations.compactMap { item in
            let key = Self.contentKey(item)
            guard let image = made[key] ?? Self.render(item, video: video) else { return nil }
            made[key] = image; keep[key] = image
            // A drawing is made where it lies; everything else is made at the origin and put in its place.
            guard item.kind != .stroke else { return Piece(annotation: item, image: image) }
            let x = item.x * video.width - image.extent.width / 2, y = (1 - item.y) * video.height - image.extent.height / 2
            return Piece(annotation: item, image: image.transformed(by: CGAffineTransform(translationX: x.rounded(), y: y.rounded())))
        }
        drawn = keep
    }

    private let drawn: [String: CIImage]

    /// Everything that changes what the picture of `item` looks like (not where or when it shows).
    private static func contentKey(_ item: StudioAnnotation) -> String {
        "\(item.kind.rawValue)|\(item.text)|\(item.size)|\(item.style?.hashValue ?? 0)|\(item.imagePath ?? "")|\(item.opacityLevel ?? 1)|\(item.path ?? [])"
    }

    /// `frame` (the video's own picture, y up) with every annotation showing at `source` seconds drawn on it.
    func draw(on frame: CIImage, atSource source: Double) -> CIImage {
        var result = frame
        for piece in pieces {
            guard let presence = piece.annotation.presence(at: source) else { continue }
            var image = piece.image
            if presence.entering < 1 { image = Self.animate(image, piece.annotation.animationIn ?? .fade, progress: presence.entering, picture: frame.extent) }
            if presence.leaving < 1 { image = Self.animate(image, piece.annotation.animationOut ?? .fade, progress: presence.leaving, picture: frame.extent) }
            result = image.composited(over: result)
        }
        return result.cropped(to: frame.extent)
    }

    private static func faded(_ image: CIImage, _ opacity: Double) -> CIImage {
        image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(max(0, min(1, opacity))))])
    }

    static func animate(_ image: CIImage, _ animation: TextAnimation, progress: Double, picture: CGRect) -> CIImage {
        let p = max(0, min(1, progress))
        let eased = 1 - pow(1 - p, 3)
        let away = CGFloat(1 - eased)
        let travel = min(picture.width, picture.height) * 0.12
        let box = image.extent
        func moved(_ dx: CGFloat, _ dy: CGFloat) -> CIImage { faded(image.transformed(by: CGAffineTransform(translationX: dx, y: dy)), eased) }
        switch animation {
        case .none: return image
        case .fade: return faded(image, p)
        case .slideUp: return moved(0, -travel * away)
        case .slideDown: return moved(0, travel * away)
        case .slideLeft: return moved(travel * away, 0)
        case .slideRight: return moved(-travel * away, 0)
        case .pop:
            // A little past full size on the way in.
            let back = p - 1
            let scale = CGFloat(max(0.01, 0.6 + 0.4 * (1 + 2.7 * back * back * back + 1.7 * back * back)))
            return faded(image.transformed(by: CGAffineTransform(translationX: -box.midX, y: -box.midY)
                .concatenating(CGAffineTransform(scaleX: scale, y: scale)).concatenating(CGAffineTransform(translationX: box.midX, y: box.midY))), min(1, p * 2))
        case .blur:
            let sigma = Double(away) * Double(box.height) * 0.25
            return faded(sigma > 0.3 ? image.clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: box.insetBy(dx: -sigma * 2, dy: -sigma * 2)).cropped(to: box) : image, p)
        case .typewriter:
            return image.cropped(to: CGRect(x: box.minX, y: box.minY, width: (box.width * CGFloat(p)).rounded(), height: box.height))
        }
    }

    /// The picture of `item`. A drawing comes placed where it lies; anything else has its bottom left at the origin.
    fileprivate static func render(_ item: StudioAnnotation, video: CGSize) -> CIImage? {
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
            }
        case .image:
            guard let path = item.imagePath, let file = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
            let width = max(8, (item.size * video.width).rounded())
            guard let picture = CGImageSourceCreateThumbnailAtIndex(file, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                      kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: max(width, video.height * 2)] as CFDictionary),
                  picture.width > 0 else { return nil }
            let size = CGSize(width: width, height: max(1, (width * CGFloat(picture.height) / CGFloat(picture.width)).rounded()))
            let opacity = item.opacityLevel ?? 1
            return bitmap(size) { c in
                c.setAlpha(opacity)
                c.interpolationQuality = .high
                c.draw(picture, in: CGRect(origin: .zero, size: size))
            }
        case .text:
            let string = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !string.isEmpty else { return nil }
            let style = item.style ?? TextStyle()
            let font = style.font(size: max(10, item.size * video.height))
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = style.alignment == .left ? .left : (style.alignment == .right ? .right : .center)
            paragraph.lineHeightMultiple = min(max(style.lineSpacing, 0.8), 2)
            let color = NSColor(cgColor: style.color.cg) ?? .white
            var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]
            let fill = NSAttributedString(string: string, attributes: attributes)
            // Long text wraps within the picture.
            let limit = CGSize(width: video.width * 0.94, height: video.height * 2)
            let bounds = fill.boundingRect(with: limit, options: [.usesLineFragmentOrigin, .usesFontLeading])
            let text = CGSize(width: ceil(bounds.width), height: ceil(bounds.height))
            let padX = font.pointSize * 0.6, padY = font.pointSize * 0.3
            let size = CGSize(width: ceil(text.width + 2 * padX), height: ceil(text.height + 2 * padY))
            var outlined: NSAttributedString?
            if style.outline > 0 {
                // Drawn first and twice as wide, so the letters on top keep their full shape.
                attributes[.strokeColor] = NSColor(cgColor: style.outlineColor.cg) ?? .black
                attributes[.strokeWidth] = style.outline * 200
                outlined = NSAttributedString(string: string, attributes: attributes)
            }
            return bitmap(size) { c in
                if style.backOpacity > 0 {
                    c.setFillColor(style.backColor.cg.copy(alpha: style.backOpacity) ?? style.backColor.cg)
                    c.addPath(CGPath(roundedRect: CGRect(origin: .zero, size: size), cornerWidth: font.pointSize * 0.4, cornerHeight: font.pointSize * 0.4, transform: nil)); c.fillPath()
                }
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
                let area = CGRect(x: padX, y: padY, width: text.width, height: text.height)
                if style.shadow { c.setShadow(offset: CGSize(width: 0, height: -font.pointSize * 0.06), blur: font.pointSize * 0.18, color: CGColor(gray: 0, alpha: 0.75)) }
                outlined?.draw(with: area, options: [.usesLineFragmentOrigin, .usesFontLeading])
                if outlined != nil { c.setShadow(offset: .zero, blur: 0, color: nil) }
                fill.draw(with: area, options: [.usesLineFragmentOrigin, .usesFontLeading])
                NSGraphicsContext.restoreGraphicsState()
            }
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

extension StudioAnnotation {
    /// Where it lies on a picture of `video` pixels, as fractions from the top left, for showing and dragging it on the preview.
    public func frame(on video: CGSize) -> CGRect? {
        guard video.width > 0, video.height > 0, let image = StudioAnnotationScene.render(self, video: video) else { return nil }
        if kind == .stroke {
            return CGRect(x: image.extent.minX / video.width, y: 1 - image.extent.maxY / video.height,
                          width: image.extent.width / video.width, height: image.extent.height / video.height)
        }
        let width = image.extent.width / video.width, height = image.extent.height / video.height
        return CGRect(x: x - width / 2, y: y - height / 2, width: width, height: height)
    }
}
