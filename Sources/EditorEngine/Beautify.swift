import CoreGraphics
import CoreModels
import Foundation
import ImageIO

/// What sits behind the picture.
public enum BeautifyBackground: Codable, Equatable, Sendable {
    /// Two colours, blended along `angle` degrees.
    case gradient(from: RGBAColor, to: RGBAColor)
    case solid(RGBAColor)
    /// A soft mesh of colour blobs over a base colour.
    case wallpaper(base: RGBAColor, blobs: [Blob])
    /// A picture of the user's, filling the background.
    case image(Data)
    case transparent

    public struct Blob: Codable, Equatable, Sendable {
        /// Position as fractions of the canvas (0...1, from the top-left) and the colour.
        public var x: Double, y: Double
        public var color: RGBAColor
        public init(x: Double, y: Double, color: RGBAColor) { (self.x, self.y, self.color) = (x, y, color) }
    }
}

public enum BeautifyFrame: String, Codable, Sendable, CaseIterable {
    case none
    case mac, macDark
    case windows, windowsDark
    case linux, linuxDark
    case terminal
    case browser, browserDark

    public var title: String {
        switch self {
        case .none: "None"
        case .mac: "Light"
        case .macDark: "Dark"
        case .windows: "Light"
        case .windowsDark: "Dark"
        case .linux: "Light"
        case .linuxDark: "Dark"
        case .terminal: "Terminal"
        case .browser: "Light"
        case .browserDark: "Dark"
        }
    }

    /// The family a frame belongs to, for grouping in the panel.
    public enum Family: String, CaseIterable, Sendable {
        case none = "None", macOS = "macOS", windows = "Windows", linux = "Linux", browser = "Browser", other = "Other"
    }

    public var family: Family {
        switch self {
        case .none: .none
        case .mac, .macDark: .macOS
        case .windows, .windowsDark: .windows
        case .linux, .linuxDark: .linux
        case .browser, .browserDark: .browser
        case .terminal: .other
        }
    }

    public static func frames(in family: Family) -> [BeautifyFrame] { allCases.filter { $0.family == family } }

    public var isDark: Bool { self == .macDark || self == .windowsDark || self == .linuxDark || self == .terminal || self == .browserDark }
    public var isBrowser: Bool { self == .browser || self == .browserDark }

    /// The height of the title bar, in points.
    var barHeight: CGFloat {
        switch self {
        case .none: 0
        case .mac, .macDark, .terminal: 32
        case .windows, .windowsDark: 36
        case .linux, .linuxDark: 38
        case .browser, .browserDark: 44
        }
    }
}

public enum BeautifyShadow: Int, Codable, Sendable, CaseIterable {
    case off, soft, medium, strong

    public var title: String {
        switch self {
        case .off: "Off"
        case .soft: "Soft"
        case .medium: "Medium"
        case .strong: "Strong"
        }
    }
    var strength: CGFloat {
        switch self {
        case .off: 0
        case .soft: 0.5
        case .medium: 1
        case .strong: 1.6
        }
    }
}

/// How the exported picture is dressed up: a background, padding, rounded corners, a shadow and a window frame.
/// All measures are in points (a Retina capture is drawn at twice as many pixels).
public struct BeautifyStyle: Codable, Equatable, Sendable {
    public var background: BeautifyBackground
    public var angle: Double
    public var padding: Double
    public var cornerRadius: Double
    public var shadow: BeautifyShadow
    public var frame: BeautifyFrame
    public var windowTitle: String
    public var windowURL: String
    /// Width : height of the finished picture; nil keeps whatever the padding gives.
    public var aspectRatio: Double?

    public init(background: BeautifyBackground = .transparent, angle: Double = 135, padding: Double = 0, cornerRadius: Double = 6,
                shadow: BeautifyShadow = .soft, frame: BeautifyFrame = .none, windowTitle: String = "", windowURL: String = "",
                aspectRatio: Double? = nil) {
        self.background = background
        self.angle = angle
        self.padding = min(max(padding, 0), 400)
        self.cornerRadius = min(max(cornerRadius, 0), 80)
        self.shadow = shadow
        self.frame = frame
        self.windowTitle = windowTitle
        self.windowURL = windowURL
        self.aspectRatio = aspectRatio.flatMap { $0 > 0.05 && $0 < 20 ? $0 : nil }
    }

    /// Nothing is added: the picture is exported as it is.
    public var isPlain: Bool {
        if case .transparent = background, padding == 0, frame == .none, aspectRatio == nil { return true }
        return false
    }

    // MARK: Looks

    public struct Look: Sendable, Identifiable {
        public let name: String
        public let style: BeautifyStyle
        public var id: String { name }
        /// The two colours that preview the look in the Looks row.
        public let swatch: (RGBAColor, RGBAColor)?
    }

    private static func hex(_ value: String) -> RGBAColor { RGBAColor(hex: value) ?? .black }

    public static let gradients: [(name: String, from: RGBAColor, to: RGBAColor)] = [
        ("Soft", hex("#CFE8F1"), hex("#EAF5F9")), ("Ocean", hex("#1D87A9"), hex("#0B3C52")), ("Sunset", hex("#FF8A5B"), hex("#D6336C")),
        ("Violet", hex("#7B61FF"), hex("#2B1B6B")), ("Mono", hex("#3A424B"), hex("#14181C")), ("Mint", hex("#9BE3C3"), hex("#2FBF71")),
        ("Sand", hex("#F6D9A8"), hex("#E8A87C")), ("Night", hex("#0F2027"), hex("#2C5364")),
        ("Peach", hex("#FFE0C2"), hex("#FF9E9E")), ("Candy", hex("#FF6FD8"), hex("#3813C2")), ("Lime", hex("#D4FC79"), hex("#38A169")),
        ("Aurora", hex("#00C9A7"), hex("#845EC2")), ("Fire", hex("#F9D423"), hex("#E5383B")), ("Slate", hex("#D7DEE5"), hex("#8796A5")),
        ("Berry", hex("#C33764"), hex("#1D2671")), ("Sky", hex("#56CCF2"), hex("#2F80ED")),
    ]

    public static let solids: [(name: String, color: RGBAColor)] = [
        ("White", hex("#FFFFFF")), ("Paper", hex("#F4F1EA")), ("Mist", hex("#DCE6EC")), ("Teal", hex("#1D87A9")),
        ("Ink", hex("#14181C")), ("Rose", hex("#F4C7D3")),
        ("Slate", hex("#3A424B")), ("Sky", hex("#BFE3F5")), ("Mint", hex("#CDEFDD")), ("Butter", hex("#FFF1B8")),
        ("Peach", hex("#FFD8C2")), ("Lilac", hex("#DCD3FF")), ("Navy", hex("#0B1F3A")), ("Forest", hex("#1F4D3A")),
    ]

    public static let wallpapers: [(name: String, base: RGBAColor, blobs: [BeautifyBackground.Blob])] = [
        ("Dawn", hex("#2B1B6B"), [.init(x: 0.2, y: 0.2, color: hex("#FFD6A5")), .init(x: 0.85, y: 0.15, color: hex("#FF9AA2")), .init(x: 0.6, y: 0.9, color: hex("#7B61FF"))]),
        ("Lagoon", hex("#0B3C52"), [.init(x: 0.15, y: 0.8, color: hex("#2FBF71")), .init(x: 0.8, y: 0.2, color: hex("#1D87A9"))]),
        ("Orchid", hex("#1B1340"), [.init(x: 0.8, y: 0.8, color: hex("#FF8AD8")), .init(x: 0.2, y: 0.2, color: hex("#7B61FF"))]),
        ("Dune", hex("#B86B4B"), [.init(x: 0.3, y: 0.25, color: hex("#FFF1D0")), .init(x: 0.8, y: 0.8, color: hex("#E8A87C"))]),
        ("Glacier", hex("#3E8FB0"), [.init(x: 0.2, y: 0.3, color: hex("#FFFFFF")), .init(x: 0.8, y: 0.7, color: hex("#8FD3E8"))]),
        ("Ember", hex("#2A0E10"), [.init(x: 0.75, y: 0.25, color: hex("#FFB020")), .init(x: 0.2, y: 0.8, color: hex("#E5383B"))]),
        ("Meadow", hex("#12372A"), [.init(x: 0.25, y: 0.3, color: hex("#B7E4C7")), .init(x: 0.8, y: 0.75, color: hex("#52B788"))]),
        ("Candy", hex("#2D1E5F"), [.init(x: 0.2, y: 0.75, color: hex("#FF6FB5")), .init(x: 0.85, y: 0.2, color: hex("#6EC6FF"))]),
        ("Cotton", hex("#F6E6F5"), [.init(x: 0.2, y: 0.25, color: hex("#FFC8DD")), .init(x: 0.8, y: 0.8, color: hex("#BDE0FE"))]),
        ("Midnight", hex("#050B1A"), [.init(x: 0.3, y: 0.3, color: hex("#3A0CA3")), .init(x: 0.8, y: 0.7, color: hex("#4361EE"))]),
    ]

    private static func gradient(_ index: Int, padding: Double, radius: Double, shadow: BeautifyShadow, frame: BeautifyFrame) -> BeautifyStyle {
        BeautifyStyle(background: .gradient(from: gradients[index].from, to: gradients[index].to), padding: padding, cornerRadius: radius,
                      shadow: shadow, frame: frame, windowTitle: "", windowURL: "")
    }

    public static let looks: [Look] = [
        Look(name: "Plain", style: BeautifyStyle(background: .transparent, padding: 0, cornerRadius: 6, shadow: .medium), swatch: nil),
        Look(name: "Clean", style: gradient(0, padding: 56, radius: 12, shadow: .soft, frame: .none), swatch: (gradients[0].from, gradients[0].to)),
        Look(name: "Ocean", style: gradient(1, padding: 64, radius: 12, shadow: .medium, frame: .mac), swatch: (gradients[1].from, gradients[1].to)),
        Look(name: "Sunset", style: gradient(2, padding: 72, radius: 14, shadow: .medium, frame: .mac), swatch: (gradients[2].from, gradients[2].to)),
        Look(name: "Violet", style: gradient(3, padding: 64, radius: 12, shadow: .strong, frame: .browser), swatch: (gradients[3].from, gradients[3].to)),
        Look(name: "Mono", style: gradient(4, padding: 48, radius: 10, shadow: .medium, frame: .browser), swatch: (gradients[4].from, gradients[4].to)),
        Look(name: "Dawn", style: BeautifyStyle(background: .wallpaper(base: wallpapers[0].base, blobs: wallpapers[0].blobs), padding: 72,
                                                cornerRadius: 14, shadow: .medium, frame: .mac), swatch: (wallpapers[0].blobs[0].color, wallpapers[0].base)),
        Look(name: "Mint", style: gradient(5, padding: 56, radius: 12, shadow: .soft, frame: .none), swatch: (gradients[5].from, gradients[5].to)),
    ]
}

/// Ready-made answers to "what is this picture for?": each sets the shape, spacing and frame, and keeps the background chosen.
public struct BeautifyUseCase: Sendable, Identifiable {
    public let name: String
    public let detail: String
    public let apply: @Sendable (BeautifyStyle) -> BeautifyStyle
    public var id: String { name }

    private static func base(_ style: BeautifyStyle) -> BeautifyStyle {
        // Without a background there is nothing to frame the picture with: start from the soft gradient.
        var result = style
        if case .transparent = result.background { let g = BeautifyStyle.gradients[0]; result.background = .gradient(from: g.from, to: g.to) }
        return result
    }

    public static let all: [BeautifyUseCase] = [
        BeautifyUseCase(name: "Social post", detail: "Wide 16:9 for X, LinkedIn and blogs") { style in
            var s = base(style); s.aspectRatio = 16.0 / 9; s.padding = 72; s.cornerRadius = 14; s.shadow = .medium; return s },
        BeautifyUseCase(name: "Square", detail: "1:1 for Instagram and chats") { style in
            var s = base(style); s.aspectRatio = 1; s.padding = 64; s.cornerRadius = 14; s.shadow = .medium; return s },
        BeautifyUseCase(name: "Docs and tutorials", detail: "Tight, with a window bar") { style in
            var s = base(style); s.aspectRatio = nil; s.padding = 32; s.cornerRadius = 10; s.shadow = .soft
            if s.frame == .none { s.frame = .mac }; return s },
        BeautifyUseCase(name: "Slide", detail: "16:9 with room around it") { style in
            var s = base(style); s.aspectRatio = 16.0 / 9; s.padding = 110; s.cornerRadius = 12; s.shadow = .strong; return s },
        BeautifyUseCase(name: "Clean edge", detail: "Just a soft shadow, no background") { style in
            var s = style; s.background = .transparent; s.aspectRatio = nil; s.padding = 28; s.cornerRadius = 10; s.shadow = .medium; s.frame = .none; return s },
    ]
}

/// Draws a picture inside its `BeautifyStyle`.
public enum BeautifyRenderer {
    /// The size of the finished picture, in pixels.
    public static func outputSize(for image: CGSize, scale: CGFloat, style: BeautifyStyle) -> CGSize {
        let pad = CGFloat(style.padding) * scale
        let bar = style.frame.barHeight * scale
        var width = image.width + 2 * pad
        var height = image.height + bar + 2 * pad
        if let ratio = style.aspectRatio.map({ CGFloat($0) }) {
            width = max(width, height * ratio)
            height = width / ratio
            if height < image.height + bar + 2 * pad { height = image.height + bar + 2 * pad; width = height * ratio }
        }
        return CGSize(width: width.rounded(), height: height.rounded())
    }

    /// The picture with the style applied. Returns the picture unchanged when the style adds nothing.
    public static func render(_ image: CGImage, scale: CGFloat, style: BeautifyStyle) -> CGImage? {
        guard !style.isPlain else { return image }
        let scale = max(scale, 1)
        let size = outputSize(for: CGSize(width: image.width, height: image.height), scale: scale, style: style)
        let w = Int(size.width), h = Int(size.height)
        guard w >= 1, h >= 1, w <= 30_000, h <= 30_000,
              let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        // Work with the origin at the top-left, like the rest of the editor.
        context.translateBy(x: 0, y: CGFloat(h))
        context.scaleBy(x: 1, y: -1)
        let canvas = CGRect(x: 0, y: 0, width: w, height: h)
        drawBackground(style, in: context, rect: canvas)

        let bar = style.frame.barHeight * scale
        let contentSize = CGSize(width: CGFloat(image.width), height: CGFloat(image.height) + bar)
        let window = CGRect(x: ((size.width - contentSize.width) / 2).rounded(), y: ((size.height - contentSize.height) / 2).rounded(),
                            width: contentSize.width, height: contentSize.height)
        let radius = min(CGFloat(style.cornerRadius) * scale, min(window.width, window.height) / 2)
        let windowPath = CGPath(roundedRect: window, cornerWidth: radius, cornerHeight: radius, transform: nil)

        if style.shadow != .off {
            let k = style.shadow.strength * scale
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -18 * k), blur: 48 * k, color: CGColor(gray: 0, alpha: 0.42))
            context.addPath(windowPath)
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fillPath()
            context.restoreGState()
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -2 * k), blur: 6 * k, color: CGColor(gray: 0, alpha: 0.2))
            context.addPath(windowPath)
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fillPath()
            context.restoreGState()
        }

        context.saveGState()
        context.addPath(windowPath)
        context.clip()
        if bar > 0 { drawTitleBar(style, in: context, rect: CGRect(x: window.minX, y: window.minY, width: window.width, height: bar), scale: scale) }
        // The picture itself (a y-down context: flip it upright).
        let pictureRect = CGRect(x: window.minX, y: window.minY + bar, width: CGFloat(image.width), height: CGFloat(image.height))
        context.saveGState()
        context.translateBy(x: pictureRect.minX, y: pictureRect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: pictureRect.size))
        context.restoreGState()
        context.restoreGState()
        return context.makeImage()
    }

    // MARK: Pieces

    private static func drawBackground(_ style: BeautifyStyle, in context: CGContext, rect: CGRect) {
        switch style.background {
        case .transparent:
            break
        case .solid(let color):
            context.setFillColor(color.cgColor); context.fill(rect)
        case .gradient(let from, let to):
            let space = CGColorSpace(name: CGColorSpace.sRGB)!
            guard let gradient = CGGradient(colorsSpace: space, colors: [from.cgColor, to.cgColor] as CFArray, locations: [0, 1]) else { return }
            // CSS-style angle: 0° points up, 90° points right, 135° runs to the bottom right.
            let radians = style.angle * .pi / 180
            let direction = CGPoint(x: sin(radians), y: -cos(radians))
            let half = abs(direction.x) * rect.width / 2 + abs(direction.y) * rect.height / 2
            let center = CGPoint(x: rect.midX, y: rect.midY)
            context.saveGState()
            context.clip(to: rect)
            context.drawLinearGradient(gradient,
                                       start: CGPoint(x: center.x - direction.x * half, y: center.y - direction.y * half),
                                       end: CGPoint(x: center.x + direction.x * half, y: center.y + direction.y * half),
                                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            context.restoreGState()
        case .wallpaper(let base, let blobs):
            context.setFillColor(base.cgColor); context.fill(rect)
            let space = CGColorSpace(name: CGColorSpace.sRGB)!
            context.saveGState()
            context.clip(to: rect)
            for blob in blobs {
                let clear = RGBAColor(red: blob.color.red, green: blob.color.green, blue: blob.color.blue, alpha: 0)
                guard let gradient = CGGradient(colorsSpace: space, colors: [blob.color.cgColor, clear.cgColor] as CFArray, locations: [0, 1]) else { continue }
                let center = CGPoint(x: rect.minX + rect.width * blob.x, y: rect.minY + rect.height * blob.y)
                context.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center,
                                           endRadius: max(rect.width, rect.height) * 0.62, options: [])
            }
            context.restoreGState()
        case .image(let data):
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let picture = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return }
            // Fill the background without stretching the picture: scale to cover, centre, and let the edges fall off.
            let cover = max(rect.width / CGFloat(picture.width), rect.height / CGFloat(picture.height))
            let drawn = CGSize(width: CGFloat(picture.width) * cover, height: CGFloat(picture.height) * cover)
            context.saveGState()
            context.clip(to: rect)
            context.translateBy(x: rect.midX - drawn.width / 2, y: rect.midY + drawn.height / 2)
            context.scaleBy(x: 1, y: -1)
            context.draw(picture, in: CGRect(origin: .zero, size: drawn))
            context.restoreGState()
        }
    }

    private static func drawTitleBar(_ style: BeautifyStyle, in context: CGContext, rect: CGRect, scale: CGFloat) {
        let frame = style.frame
        let dark = frame.isDark
        func gray(_ light: CGFloat, _ darkValue: CGFloat) -> CGColor { CGColor(gray: dark ? darkValue : light, alpha: 1) }
        let barColor: CGColor = frame == .terminal ? CGColor(red: 0.17, green: 0.17, blue: 0.18, alpha: 1) : gray(0.945, 0.15)
        context.setFillColor(barColor)
        context.fill(rect)
        context.setFillColor(gray(0.867, dark ? 0.08 : 0))
        context.fill(CGRect(x: rect.minX, y: rect.maxY - scale, width: rect.width, height: scale))

        let ink = dark ? RGBAColor(red: 0.82, green: 0.84, blue: 0.86, alpha: 1) : RGBAColor(red: 0.29, green: 0.34, blue: 0.4, alpha: 1)
        var text = AnnotationStyle(strokeColor: ink)
        text.fontName = frame == .terminal ? "Menlo" : "Helvetica Neue"
        text.fontSize = Double(12 * scale)
        text.alignment = .center

        func lights(at x: CGFloat) {
            let dot = 11 * scale
            let colors = [CGColor(red: 1, green: 0.373, blue: 0.341, alpha: 1), CGColor(red: 0.996, green: 0.737, blue: 0.18, alpha: 1),
                          CGColor(red: 0.157, green: 0.784, blue: 0.251, alpha: 1)]
            for (index, color) in colors.enumerated() {
                context.setFillColor(color)
                context.fillEllipse(in: CGRect(x: rect.minX + x + CGFloat(index) * 18 * scale, y: rect.midY - dot / 2, width: dot, height: dot))
            }
        }

        switch frame {
        case .none:
            break
        case .mac, .macDark, .terminal:
            lights(at: 14 * scale)
            if !style.windowTitle.isEmpty { TextRenderer.draw(style.windowTitle, in: rect.insetBy(dx: 80 * scale, dy: 0), style: text, verticallyCentered: true, in: context) }
        case .browser, .browserDark:
            lights(at: 14 * scale)
            let field = CGRect(x: rect.minX + 80 * scale, y: rect.midY - 13 * scale, width: max(rect.width - 160 * scale, 40 * scale), height: 26 * scale)
            context.setFillColor(gray(1, 0.1))
            context.addPath(CGPath(roundedRect: field, cornerWidth: 8 * scale, cornerHeight: 8 * scale, transform: nil))
            context.fillPath()
            if !style.windowURL.isEmpty { TextRenderer.draw(style.windowURL, in: field, style: text, verticallyCentered: true, in: context) }
        case .windows, .windowsDark:
            // Title at the left; minimise, maximise and close at the right, each a wide button, as Windows 11 draws them.
            var left = text
            left.alignment = .left
            if !style.windowTitle.isEmpty {
                TextRenderer.draw(style.windowTitle, in: CGRect(x: rect.minX + 14 * scale, y: rect.minY, width: rect.width - 170 * scale, height: rect.height), style: left, verticallyCentered: true, in: context)
            }
            let button = 46 * scale
            context.setStrokeColor(ink.cgColor)
            context.setLineWidth(1.1 * scale)
            context.setLineCap(.butt)
            for index in 0..<3 {
                let cx = rect.maxX - button * (2.5 - CGFloat(index)), cy = rect.midY, r = 5 * scale
                switch index {
                case 0: context.move(to: CGPoint(x: cx - r, y: cy)); context.addLine(to: CGPoint(x: cx + r, y: cy)); context.strokePath()
                case 1: context.stroke(CGRect(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r))
                default:
                    context.move(to: CGPoint(x: cx - r, y: cy - r)); context.addLine(to: CGPoint(x: cx + r, y: cy + r))
                    context.move(to: CGPoint(x: cx + r, y: cy - r)); context.addLine(to: CGPoint(x: cx - r, y: cy + r))
                    context.strokePath()
                }
            }
        case .linux, .linuxDark:
            // A centred bold title and three round buttons at the right (minimise, maximise, close), as Ubuntu's Yaru does.
            var bold = text
            bold.bold = true
            if !style.windowTitle.isEmpty { TextRenderer.draw(style.windowTitle, in: rect.insetBy(dx: 110 * scale, dy: 0), style: bold, verticallyCentered: true, in: context) }
            let d = 18 * scale
            for index in 0..<3 {
                let cx = rect.maxX - 16 * scale - CGFloat(2 - index) * 26 * scale
                let circle = CGRect(x: cx - d / 2, y: rect.midY - d / 2, width: d, height: d)
                context.setFillColor(index == 2 ? CGColor(red: 0.914, green: 0.322, blue: 0.125, alpha: 1) : gray(0.82, 0.28))
                context.fillEllipse(in: circle)
                context.setStrokeColor(index == 2 ? CGColor(gray: 1, alpha: 1) : ink.cgColor)
                context.setLineWidth(1.2 * scale)
                let r = 3.2 * scale
                switch index {
                case 0: context.move(to: CGPoint(x: cx - r, y: circle.midY + r)); context.addLine(to: CGPoint(x: cx + r, y: circle.midY + r)); context.strokePath()
                case 1: context.stroke(CGRect(x: cx - r, y: circle.midY - r, width: 2 * r, height: 2 * r))
                default:
                    context.move(to: CGPoint(x: cx - r, y: circle.midY - r)); context.addLine(to: CGPoint(x: cx + r, y: circle.midY + r))
                    context.move(to: CGPoint(x: cx + r, y: circle.midY - r)); context.addLine(to: CGPoint(x: cx - r, y: circle.midY + r))
                    context.strokePath()
                }
            }
        }
    }
}

/// The parts of a framed picture that never change from one video frame to the next, drawn once: the background, shadow and window bar
/// with a hole where the video goes, and a soft-edged mask of that hole. A video frame is then only moved and blended onto them.
public struct BeautifyStage: Sendable {
    /// Pixels of the finished picture.
    public let size: CGSize
    /// Where the video goes, in pixels with the origin at the top left.
    public let video: CGRect
    /// Background, shadow and window bar. The video's area is transparent.
    public let backdrop: CGImage
    /// White where the video shows (rounded at the window's corners), black elsewhere. Same size as the picture.
    public let mask: CGImage
}

extension BeautifyRenderer {
    /// How many pixels a point of the style is worth for a video this wide: a 2560-pixel recording is a 1280-point screen at 2x.
    public static func scale(forVideoWidth width: CGFloat) -> CGFloat { max(1, width / 1280) }

    /// The finished size for a video of `video` pixels, even in both directions (video encoders need that).
    public static func stageSize(forVideo video: CGSize, style: BeautifyStyle) -> CGSize {
        let size = outputSize(for: video, scale: scale(forVideoWidth: video.width), style: style)
        return CGSize(width: max(2, Int(size.width) & ~1), height: max(2, Int(size.height) & ~1))
    }

    public static func stage(forVideo video: CGSize, style: BeautifyStyle) -> BeautifyStage? {
        let scale = scale(forVideoWidth: video.width)
        let size = stageSize(forVideo: video, style: style)
        let w = Int(size.width), h = Int(size.height)
        guard video.width >= 1, video.height >= 1, w <= 16_384, h <= 16_384 else { return nil }
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info),
              let maskContext = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        for c in [context, maskContext] {
            c.interpolationQuality = .high
            c.translateBy(x: 0, y: CGFloat(h))
            c.scaleBy(x: 1, y: -1)                         // origin at the top left, like the editor
        }
        let canvas = CGRect(x: 0, y: 0, width: w, height: h)
        drawBackground(style, in: context, rect: canvas)

        let bar = style.frame.barHeight * scale
        let content = CGSize(width: video.width.rounded(), height: video.height.rounded() + bar)
        let window = CGRect(x: ((CGFloat(w) - content.width) / 2).rounded(), y: ((CGFloat(h) - content.height) / 2).rounded(),
                            width: content.width, height: content.height)
        let radius = min(CGFloat(style.cornerRadius) * scale, min(window.width, window.height) / 2)
        let path = CGPath(roundedRect: window, cornerWidth: radius, cornerHeight: radius, transform: nil)

        if style.shadow != .off {
            let k = style.shadow.strength * scale
            for (offset, blur, alpha) in [(18 * k, 48 * k, 0.42), (2 * k, 6 * k, 0.2)] {
                context.saveGState()
                context.setShadow(offset: CGSize(width: 0, height: -offset), blur: blur, color: CGColor(gray: 0, alpha: alpha))
                context.addPath(path)
                context.setFillColor(CGColor(gray: 1, alpha: 1))
                context.fillPath()
                context.restoreGState()
            }
        }
        // The window's own area is cut out of the shadow (which was drawn under it), then the title bar is drawn in the hole.
        context.saveGState()
        context.setBlendMode(.clear)
        context.addPath(path)
        context.fillPath()
        context.restoreGState()
        if bar > 0 {
            context.saveGState()
            context.addPath(path)
            context.clip()
            drawTitleBar(style, in: context, rect: CGRect(x: window.minX, y: window.minY, width: window.width, height: bar), scale: scale)
            context.restoreGState()
        }

        let picture = CGRect(x: window.minX, y: window.minY + bar, width: video.width.rounded(), height: video.height.rounded())
        maskContext.setFillColor(gray: 0, alpha: 1)
        maskContext.fill(canvas)
        maskContext.saveGState()
        maskContext.addPath(path)
        maskContext.clip()
        maskContext.setFillColor(gray: 1, alpha: 1)
        maskContext.fill(picture)
        maskContext.restoreGState()

        guard let backdrop = context.makeImage(), let mask = maskContext.makeImage() else { return nil }
        return BeautifyStage(size: size, video: picture, backdrop: backdrop, mask: mask)
    }
}
