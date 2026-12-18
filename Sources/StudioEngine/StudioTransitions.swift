import CoreImage
import Foundation

public enum TransitionKind: String, Codable, CaseIterable, Sendable {
    case dissolve, fadeBlack, fadeWhite, slideLeft, slideRight, slideUp, slideDown, pushLeft, pushRight, wipeLeft, wipeRight, zoom

    public var title: String {
        switch self {
        case .dissolve: "Dissolve"
        case .fadeBlack: "Through black"
        case .fadeWhite: "Through white"
        case .slideLeft: "Slide left"
        case .slideRight: "Slide right"
        case .slideUp: "Slide up"
        case .slideDown: "Slide down"
        case .pushLeft: "Push left"
        case .pushRight: "Push right"
        case .wipeLeft: "Wipe left"
        case .wipeRight: "Wipe right"
        case .zoom: "Zoom"
        }
    }

    public var symbol: String {
        switch self {
        case .dissolve: "circle.lefthalf.filled"
        case .fadeBlack: "moon.fill"
        case .fadeWhite: "sun.max.fill"
        case .slideLeft: "arrow.left.to.line"
        case .slideRight: "arrow.right.to.line"
        case .slideUp: "arrow.up.to.line"
        case .slideDown: "arrow.down.to.line"
        case .pushLeft: "arrow.left.arrow.right"
        case .pushRight: "arrow.right.arrow.left"
        case .wipeLeft: "rectangle.lefthalf.inset.filled.arrow.left"
        case .wipeRight: "rectangle.righthalf.inset.filled.arrow.right"
        case .zoom: "arrow.up.left.and.arrow.down.right"
        }
    }

    /// The picture part way (0...1) from `from` to `to`, both covering `frame`.
    public func blend(from: CIImage, to: CIImage, progress: Double, frame: CGRect) -> CIImage {
        let p = min(max(progress, 0), 1)
        let eased = CGFloat(p * p * (3 - 2 * p))
        let black = CIImage(color: .black).cropped(to: frame)
        let a = from.composited(over: black).cropped(to: frame), b = to.composited(over: black).cropped(to: frame)
        func mix(_ x: CIImage, _ y: CIImage, _ t: Double) -> CIImage {
            x.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: y, kCIInputTimeKey: t]).cropped(to: frame)
        }
        func moved(_ image: CIImage, _ x: CGFloat, _ y: CGFloat) -> CIImage { image.transformed(by: CGAffineTransform(translationX: x, y: y)) }
        let w = frame.width, h = frame.height
        switch self {
        case .dissolve: return mix(a, b, p)
        case .fadeBlack, .fadeWhite:
            let color = CIImage(color: self == .fadeBlack ? .black : .white).cropped(to: frame)
            return p < 0.5 ? mix(a, color, p * 2) : mix(color, b, p * 2 - 1)
        case .slideLeft: return moved(b, w * (1 - eased), 0).composited(over: a).cropped(to: frame)
        case .slideRight: return moved(b, -w * (1 - eased), 0).composited(over: a).cropped(to: frame)
        case .slideUp: return moved(b, 0, -h * (1 - eased)).composited(over: a).cropped(to: frame)
        case .slideDown: return moved(b, 0, h * (1 - eased)).composited(over: a).cropped(to: frame)
        case .pushLeft: return moved(b, w * (1 - eased), 0).composited(over: moved(a, -w * eased, 0)).cropped(to: frame)
        case .pushRight: return moved(b, -w * (1 - eased), 0).composited(over: moved(a, w * eased, 0)).cropped(to: frame)
        case .wipeLeft:
            let edge = frame.minX + w * (1 - eased)
            return b.cropped(to: CGRect(x: edge, y: frame.minY, width: frame.maxX - edge, height: h)).composited(over: a).cropped(to: frame)
        case .wipeRight:
            return b.cropped(to: CGRect(x: frame.minX, y: frame.minY, width: w * eased, height: h)).composited(over: a).cropped(to: frame)
        case .zoom:
            let scale = 1 + eased * 0.35
            let grown = a.transformed(by: CGAffineTransform(translationX: -frame.midX, y: -frame.midY)
                .concatenating(CGAffineTransform(scaleX: scale, y: scale)).concatenating(CGAffineTransform(translationX: frame.midX, y: frame.midY))).cropped(to: frame)
            return mix(grown, b, p)
        }
    }
}

/// A join between two clips that blends them over a moment. `at` is where the second clip begins, on the source clock.
public struct ClipTransition: Codable, Equatable, Sendable {
    public static let shortest = 0.2, longest = 3.0, standard = 0.5
    public var at: Double
    public var kind: TransitionKind
    public var duration: Double

    public init(at: Double, kind: TransitionKind, duration: Double = ClipTransition.standard) {
        self.at = at; self.kind = kind
        self.duration = min(max(duration, Self.shortest), Self.longest)
    }
}
