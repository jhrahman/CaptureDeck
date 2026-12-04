import CoreGraphics
import Foundation
import ImageIO

/// What a stamp shows.
public enum StampContent: Codable, Equatable, Sendable {
    /// One of the built-in vector symbols (a check mark, a flag...), drawn in the stamp's colour.
    case symbol(String)
    /// An emoji, drawn in full colour.
    case emoji(String)
    /// The user's own picture (any format the system reads), kept inside the saved file.
    case image(Data)
}

/// The built-in stamps: a name and the path of a 24 × 24 drawing.
public enum StampLibrary {
    public struct Symbol: Sendable, Identifiable, Equatable {
        public let id: String
        public let title: String
        public let path: String
    }

    public static let symbols: [Symbol] = [
        .init(id: "check", title: "Check", path: "M5 12l4 4 10-10"),
        .init(id: "cross", title: "Cross", path: "M6 6l12 12M18 6L6 18"),
        .init(id: "warning", title: "Warning", path: "M12 4L3 20h18zM12 10v4M12 17h.01"),
        .init(id: "question", title: "Question", path: "M12 4a8 8 0 100 16 8 8 0 000-16zM9.5 9.5a2.5 2.5 0 114 2c-1 .8-1.5 1.2-1.5 2.5M12 17h.01"),
        .init(id: "star", title: "Star", path: "M12 4l2.4 5 5.6.8-4 3.9 1 5.5-5-2.7-5 2.7 1-5.5-4-3.9 5.6-.8z"),
        .init(id: "heart", title: "Heart", path: "M12 19s-7-4.5-7-10a4 4 0 017-2.5A4 4 0 0119 9c0 5.5-7 10-7 10z"),
        .init(id: "flag", title: "Flag", path: "M6 20V4M6 5h11l-2 4 2 4H6"),
        .init(id: "bolt", title: "Bolt", path: "M13 3L5 13h6l-1 8 8-10h-6z"),
        .init(id: "bug", title: "Bug", path: "M9 8a3 3 0 016 0v7a3 3 0 01-6 0zM4 12h5M15 12h5M5 7l3 2M19 7l-3 2M5 18l3-2M19 18l-3-2"),
        .init(id: "lock", title: "Lock", path: "M7 11h10v9H7zM9 11V8a3 3 0 016 0v3"),
        .init(id: "eye", title: "Eye", path: "M2 12s4-7 10-7 10 7 10 7-4 7-10 7S2 12 2 12zM12 9.5a2.5 2.5 0 100 5 2.5 2.5 0 000-5z"),
        .init(id: "info", title: "Info", path: "M12 4a8 8 0 100 16 8 8 0 000-16zM12 11v5M12 8h.01"),
    ]

    public static let emoji: [String] = [
        "👍", "👎", "✅", "❌", "⚠️", "❓", "❗", "⭐", "❤️", "🔥", "🎉", "💡",
        "👀", "🐛", "🔒", "🚀", "📌", "✏️", "👉", "👆", "😀", "😅", "🤔", "😱",
    ]

    public static func symbol(id: String) -> Symbol? { symbols.first { $0.id == id } }

    private static let paths = PathCache()
    /// The drawing of a built-in symbol on a 24 × 24 grid (made once).
    static func path(for symbol: Symbol) -> CGPath { paths.path(for: symbol) }

    private final class PathCache: @unchecked Sendable {
        private let lock = NSLock()
        private var cache: [String: CGPath] = [:]
        func path(for symbol: Symbol) -> CGPath {
            lock.lock(); defer { lock.unlock() }
            if let cached = cache[symbol.id] { return cached }
            let made = SVGPathParser.path(symbol.path)
            cache[symbol.id] = made
            return made
        }
    }
}

/// A stamp placed on the picture: a symbol, an emoji or a small picture, in a box.
public struct StampShape: AnnotationShape, Codable, Equatable {
    public static let typeID = "stamp"
    public var rect: CGRect
    public var content: StampContent

    public init(rect: CGRect, content: StampContent) {
        self.rect = rect.standardized
        self.content = content
    }

    public var geometryBounds: CGRect { rect }

    public func draw(in context: CGContext, style: AnnotationStyle) {
        switch content {
        case .symbol(let id):
            guard let symbol = StampLibrary.symbol(id: id) else { return }
            context.saveGState()
            let badge = style.fillColor.alpha > 0              // an optional round badge behind the symbol
            if badge {
                context.setFillColor(style.fillColor.cgColor)
                context.fillEllipse(in: rect)
            }
            let scale = min(rect.width, rect.height) / 24 * (badge ? 0.64 : 1)
            context.translateBy(x: rect.midX - 12 * scale, y: rect.midY - 12 * scale)
            context.scaleBy(x: scale, y: scale)
            context.setStrokeColor(style.strokeColor.cgColor)
            context.setLineWidth(CGFloat(max(style.lineWidth, 1)) / 2)      // the width setting counts in half grid units
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.addPath(StampLibrary.path(for: symbol))
            context.strokePath()
            context.restoreGState()
        case .emoji(let text):
            var emojiStyle = style
            emojiStyle.fontName = "Apple Color Emoji"
            emojiStyle.fontSize = Double(min(rect.width, rect.height)) * 0.78
            emojiStyle.alignment = .center
            emojiStyle.bold = false
            emojiStyle.italic = false
            TextRenderer.draw(text, in: rect, style: emojiStyle, verticallyCentered: true, in: context)
        case .image(let data):
            guard let image = Self.decode(data) else { return }
            // Keep the picture's proportions inside the box.
            let ratio = CGFloat(image.width) / CGFloat(max(image.height, 1))
            var target = rect
            if rect.width / max(rect.height, 1) > ratio { target.size.width = rect.height * ratio; target.origin.x = rect.midX - target.width / 2 }
            else { target.size.height = rect.width / ratio; target.origin.y = rect.midY - target.height / 2 }
            context.saveGState()
            context.translateBy(x: target.minX, y: target.maxY)          // the context is y-down: flip so the picture is upright
            context.scaleBy(x: 1, y: -1)
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(origin: .zero, size: target.size))
            context.restoreGState()
        }
    }

    public func hitTest(_ point: CGPoint, style: AnnotationStyle, tolerance: CGFloat) -> Bool {
        rect.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
    }

    public func applying(_ transform: CGAffineTransform) -> any AnnotationShape {
        let box = rect.applying(transform)
        func tidy(_ v: CGFloat) -> CGFloat { (v * 1000).rounded() / 1000 }
        return StampShape(rect: CGRect(x: tidy(box.minX), y: tidy(box.minY), width: tidy(box.width), height: tidy(box.height)), content: content)
    }

    public func payload() throws -> Data { try AnnotationJSON.encode(self) }

    // A user's picture is decoded once, not on every redraw.
    private static let images = ImageCache()
    static func decode(_ data: Data) -> CGImage? { images.image(for: data) }

    private final class ImageCache: @unchecked Sendable {
        private let lock = NSLock()
        private var cache: [Int: CGImage] = [:]
        func image(for data: Data) -> CGImage? {
            let key = data.hashValue
            lock.lock(); defer { lock.unlock() }
            if let image = cache[key] { return image }
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
            if cache.count > 24 { cache.removeAll() }
            cache[key] = image
            return image
        }
    }
}
