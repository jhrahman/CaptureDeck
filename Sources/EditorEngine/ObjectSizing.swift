import CoreGraphics
import Foundation

/// What the "Size" slider of the options bar means for each kind of object, so moving it changes the object itself and not just a
/// stored number: a stamp's side, a number's circle, or the room text needs. (A step circle is 0.9 × the size, as when it is placed.)
public enum ObjectSizing {
    /// How the step circle's radius relates to the Size setting.
    public static let stepRadiusPerSize: CGFloat = 0.9

    /// Whether the Size setting describes this object's geometry (so the bar should show the object's real size).
    public static func hasGeometricSize(_ annotation: Annotation) -> Bool {
        annotation.shape is StampShape || annotation.shape is StepShape
    }

    /// The Size an object really has now (its longer side or its circle), or nil when the setting is a text size and is stored in the style.
    public static func currentSize(of annotation: Annotation) -> Double? {
        switch annotation.shape {
        case let stamp as StampShape: Double(max(stamp.rect.width, stamp.rect.height))
        case let step as StepShape: Double(step.radius / stepRadiusPerSize)
        default: nil
        }
    }

    /// The object after its style's size changed: stamps and numbers take the new size around their centre, and text and bubbles
    /// grow or shrink to hold their words.
    public static func refit(_ annotation: Annotation) -> Annotation {
        var result = annotation
        let size = CGFloat(annotation.style.fontSize)
        switch annotation.shape {
        case let stamp as StampShape:
            let longest = max(stamp.rect.width, stamp.rect.height, 1)
            let factor = size / longest
            let c = CGPoint(x: stamp.rect.midX, y: stamp.rect.midY)
            let box = CGRect(x: c.x - stamp.rect.width * factor / 2, y: c.y - stamp.rect.height * factor / 2,
                             width: stamp.rect.width * factor, height: stamp.rect.height * factor)
            result.shape = StampShape(rect: box, content: stamp.content)
        case let step as StepShape:
            result.shape = StepShape(center: step.center, radius: size * stepRadiusPerSize, number: step.number, letters: step.letters)
        case let text as TextShape:
            let box = TextShape.fittingRect(origin: text.rect.origin, width: text.rect.width, text: text.text, style: annotation.style)
            result.shape = TextShape(rect: box, text: text.text)
        case let bubble as CalloutShape:
            let box = CalloutShape.fittingRect(origin: bubble.rect.origin, width: bubble.rect.width, text: bubble.text, style: annotation.style, oval: bubble.oval)
            // Keep the tail where it was aimed.
            result.shape = CalloutShape(rect: box, text: bubble.text, tip: bubble.tip, oval: bubble.oval)
        default:
            break
        }
        return result
    }
}
