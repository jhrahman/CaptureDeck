import CoreGraphics
import CoreModels

public enum DashStyle: String, Codable, Sendable, CaseIterable {
    case solid, dashed, dotted

    func pattern(lineWidth: CGFloat) -> [CGFloat] {
        let w = max(lineWidth, 1)
        switch self {
        case .solid: return []
        case .dashed: return [3 * w, 2 * w]
        case .dotted: return [w, 1.6 * w]
        }
    }
}

public enum TextAlignment: String, Codable, Sendable, CaseIterable {
    case left, center, right
}

/// The shape at the end of a line: nothing, an open "V", a solid arrowhead, a diamond, a dot or a cross-bar.
public enum ArrowHeadStyle: String, Codable, Sendable, CaseIterable {
    case none, open, filled, diamond, dot, bar

    public var title: String {
        switch self {
        case .none: "None"
        case .open: "Open arrow"
        case .filled: "Solid arrow"
        case .diamond: "Diamond"
        case .dot: "Dot"
        case .bar: "Bar"
        }
    }
}

/// How a redaction hides what is under it.
public enum RedactionMode: String, Sendable, Codable, CaseIterable {
    /// Gaussian blur (strength = radius). Readable at low strength: use a high one, or one of the others, for secrets.
    case blur
    /// Large blocks (strength = block size).
    case pixelate
    /// An opaque cover in the stroke color: nothing of the original remains.
    case solid
    /// Fills the area with the background around it, as if what was there had never been (smart erase).
    case erase

    public var title: String {
        switch self {
        case .blur: "Blur"
        case .pixelate: "Pixelate"
        case .solid: "Solid"
        case .erase: "Erase"
        }
    }
}

/// How an annotation looks. Sizes are in image pixels.
public struct AnnotationStyle: Equatable, Sendable, Codable {
    public var strokeColor: RGBAColor
    /// Alpha 0 means "no fill".
    public var fillColor: RGBAColor
    public var lineWidth: Double
    /// Whole-object opacity, 0...1.
    public var opacity: Double
    public var dash: DashStyle
    /// Rounded corners (rectangles only).
    public var cornerRadius: Double
    /// Text and step numbers. Sizes are image pixels; the text color is `strokeColor`.
    public var fontName: String
    public var fontSize: Double
    public var bold: Bool
    public var italic: Bool
    public var alignment: TextAlignment
    /// How strong a pixel effect is: blur radius or pixel block size (px), or magnifier zoom.
    public var strength: Double
    /// Color of the text inside bubbles. (Plain text boxes use `strokeColor` for their text.)
    public var textColor: RGBAColor
    /// What the two ends of a line look like (lines and arrows only).
    public var startHead: ArrowHeadStyle
    public var endHead: ArrowHeadStyle
    /// How a redaction brush hides what it covers.
    public var redaction: RedactionMode
    /// Extra text looks (plain text boxes). All off by default, so older files look exactly as before.
    public var underline: Bool
    public var strikethrough: Bool
    /// An outline around each letter, in image pixels (0 = none), and its color.
    public var textOutlineWidth: Double
    public var textOutlineColor: RGBAColor
    /// A soft drop shadow behind the letters.
    public var textShadow: Bool
    /// Extra space between lines and between letters, in image pixels.
    public var lineSpacing: Double
    public var letterSpacing: Double
    /// Lines and arrows drawn as if by hand: a slight bend and a second pass. Off by default, so older files look as before.
    public var sketchy: Bool
    /// A band of `outlineColor` around lines, arrows, rectangles and ellipses, this many pixels wide (0 = none), so they stay visible on any background.
    public var outlineWidth: Double
    public var outlineColor: RGBAColor

    public static let defaultTextColor = RGBAColor(hex: "#1D1D1FFF") ?? .black
    public static let defaultFontName = "Helvetica Neue"

    public init(strokeColor: RGBAColor, fillColor: RGBAColor = .clear, lineWidth: Double = 4, opacity: Double = 1,
                dash: DashStyle = .solid, cornerRadius: Double = 0,
                fontName: String = AnnotationStyle.defaultFontName, fontSize: Double = 28, bold: Bool = false, italic: Bool = false,
                alignment: TextAlignment = .left, strength: Double = 12, textColor: RGBAColor = AnnotationStyle.defaultTextColor,
                startHead: ArrowHeadStyle = .none, endHead: ArrowHeadStyle = .none, redaction: RedactionMode = .blur,
                underline: Bool = false, strikethrough: Bool = false, textOutlineWidth: Double = 0,
                textOutlineColor: RGBAColor = .white, textShadow: Bool = false, lineSpacing: Double = 0, letterSpacing: Double = 0,
                sketchy: Bool = false, outlineWidth: Double = 0, outlineColor: RGBAColor = .white) {
        self.strokeColor = strokeColor
        self.fillColor = fillColor
        self.lineWidth = Self.clampWidth(lineWidth)
        self.opacity = min(max(opacity, 0), 1)
        self.dash = dash
        self.cornerRadius = max(0, cornerRadius.isNaN ? 0 : min(cornerRadius, 1000))
        self.fontName = fontName.isEmpty ? Self.defaultFontName : fontName
        self.fontSize = fontSize.isNaN ? 28 : min(max(fontSize, 4), 400)
        self.bold = bold
        self.italic = italic
        self.alignment = alignment
        self.strength = strength.isNaN ? 12 : min(max(strength, 1), 200)
        self.textColor = textColor
        self.startHead = startHead
        self.endHead = endHead
        self.redaction = redaction
        self.underline = underline
        self.strikethrough = strikethrough
        self.textOutlineWidth = textOutlineWidth.isNaN ? 0 : min(max(textOutlineWidth, 0), 40)
        self.textOutlineColor = textOutlineColor
        self.textShadow = textShadow
        self.lineSpacing = lineSpacing.isNaN ? 0 : min(max(lineSpacing, -20), 200)
        self.letterSpacing = letterSpacing.isNaN ? 0 : min(max(letterSpacing, -20), 100)
        self.sketchy = sketchy
        self.outlineWidth = outlineWidth.isNaN ? 0 : min(max(outlineWidth, 0), 40)
        self.outlineColor = outlineColor
    }

    public static let defaultStroke = RGBAColor(hex: "#FF3B30FF") ?? .black
    public static let `default` = AnnotationStyle(strokeColor: defaultStroke)

    public static func clampWidth(_ w: Double) -> Double { w.isNaN ? 4 : min(max(w, 0), 200) }

    // Missing fields (from older or newer files) fall back to the defaults instead of failing to load.
    private enum CodingKeys: String, CodingKey { case strokeColor, fillColor, lineWidth, opacity, dash, cornerRadius, fontName, fontSize, bold, italic, alignment, strength, textColor, startHead, endHead, redaction, underline, strikethrough, textOutlineWidth, textOutlineColor, textShadow, lineSpacing, letterSpacing, sketchy, outlineWidth, outlineColor }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            strokeColor: try c.decodeIfPresent(RGBAColor.self, forKey: .strokeColor) ?? Self.defaultStroke,
            fillColor: try c.decodeIfPresent(RGBAColor.self, forKey: .fillColor) ?? .clear,
            lineWidth: try c.decodeIfPresent(Double.self, forKey: .lineWidth) ?? 4,
            opacity: try c.decodeIfPresent(Double.self, forKey: .opacity) ?? 1,
            dash: try c.decodeIfPresent(DashStyle.self, forKey: .dash) ?? .solid,
            cornerRadius: try c.decodeIfPresent(Double.self, forKey: .cornerRadius) ?? 0,
            fontName: try c.decodeIfPresent(String.self, forKey: .fontName) ?? Self.defaultFontName,
            fontSize: try c.decodeIfPresent(Double.self, forKey: .fontSize) ?? 28,
            bold: try c.decodeIfPresent(Bool.self, forKey: .bold) ?? false,
            italic: try c.decodeIfPresent(Bool.self, forKey: .italic) ?? false,
            alignment: try c.decodeIfPresent(TextAlignment.self, forKey: .alignment) ?? .left,
            strength: try c.decodeIfPresent(Double.self, forKey: .strength) ?? 12,
            textColor: try c.decodeIfPresent(RGBAColor.self, forKey: .textColor) ?? Self.defaultTextColor,
            startHead: try c.decodeIfPresent(ArrowHeadStyle.self, forKey: .startHead) ?? .none,
            endHead: try c.decodeIfPresent(ArrowHeadStyle.self, forKey: .endHead) ?? .none,
            redaction: try c.decodeIfPresent(RedactionMode.self, forKey: .redaction) ?? .blur,
            underline: try c.decodeIfPresent(Bool.self, forKey: .underline) ?? false,
            strikethrough: try c.decodeIfPresent(Bool.self, forKey: .strikethrough) ?? false,
            textOutlineWidth: try c.decodeIfPresent(Double.self, forKey: .textOutlineWidth) ?? 0,
            textOutlineColor: try c.decodeIfPresent(RGBAColor.self, forKey: .textOutlineColor) ?? .white,
            textShadow: try c.decodeIfPresent(Bool.self, forKey: .textShadow) ?? false,
            lineSpacing: try c.decodeIfPresent(Double.self, forKey: .lineSpacing) ?? 0,
            letterSpacing: try c.decodeIfPresent(Double.self, forKey: .letterSpacing) ?? 0,
            sketchy: try c.decodeIfPresent(Bool.self, forKey: .sketchy) ?? false,
            outlineWidth: try c.decodeIfPresent(Double.self, forKey: .outlineWidth) ?? 0,
            outlineColor: try c.decodeIfPresent(RGBAColor.self, forKey: .outlineColor) ?? .white)
    }
}
