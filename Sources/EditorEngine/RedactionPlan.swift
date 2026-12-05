import CoreGraphics
import CoreModels
import Foundation

/// Turns what Auto-redact found into the annotations that hide it. Each is a normal, editable object (move it, restyle it,
/// delete it), the same kind Hide Text makes, so one Undo takes them all back.
public enum RedactionPlan {
    /// Low, Medium and High for blur and pixelate.
    public static func strength(for mode: RedactionMode, level: Int) -> Double {
        let table: [Double]
        switch mode {
        case .blur: table = [10, 18, 30]
        case .pixelate: table = [8, 14, 22]
        case .solid, .erase: table = [12, 12, 12]
        }
        return table[min(max(level, 0), table.count - 1)]
    }

    public static func annotations(for findings: [PrivacyFinding], mode: RedactionMode, strengthLevel: Int, cover: RGBAColor) -> [Annotation] {
        findings.flatMap { finding in
            finding.rects.compactMap { box -> Annotation? in
                guard box.width > 0.5, box.height > 0.5 else { return nil }
                var style = AnnotationStyle(strokeColor: cover, lineWidth: 10, strength: strength(for: mode, level: strengthLevel), redaction: mode)
                // Blur and pixelation must be strong relative to the thing hidden: the slider sets the minimum.
                style.strength = min(max(style.strength, box.height * 0.5), 200)
                if finding.category == .face {
                    // One round dab, big enough to cover the whole head.
                    style.lineWidth = min(max(box.width, box.height) * 1.1, 400)
                    return Annotation(shape: RedactBrushShape(points: [CGPoint(x: box.midX, y: box.midY)]), style: style)
                }
                let thickness = max(box.height * 1.3 + 2, 8)
                let inset = box.height * 0.25
                let left = box.minX + inset, right = box.maxX - inset
                if right - left < 1 {
                    style.lineWidth = max(thickness, box.width + 6)
                    return Annotation(shape: RedactBrushShape(points: [CGPoint(x: box.midX, y: box.midY)]), style: style)
                }
                style.lineWidth = thickness
                return Annotation(shape: RedactBrushShape(points: [CGPoint(x: left, y: box.midY), CGPoint(x: right, y: box.midY)]), style: style)
            }
        }
    }
}
