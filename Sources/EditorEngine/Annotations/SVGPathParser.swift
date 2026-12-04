import CoreGraphics
import Foundation

/// Reads the path data of an SVG `d` attribute (M L H V C S Q A Z, absolute and relative) into a `CGPath`.
/// The stamps and icons of the design are written that way, so they can be drawn as vectors at any size.
public enum SVGPathParser {
    public static func path(_ data: String) -> CGPath {
        var scanner = Scanner(data)
        let path = CGMutablePath()
        var current = CGPoint.zero, start = CGPoint.zero
        var lastCubicControl: CGPoint?

        while let command = scanner.nextCommand() {
            let relative = command.isLowercase
            let upper = Character(command.uppercased())
            func point(_ x: Double, _ y: Double) -> CGPoint {
                relative ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
            }
            if upper == "Z" {
                path.closeSubpath(); current = start; lastCubicControl = nil
                continue
            }
            var first = true
            // A command's numbers can repeat: "M0 0 10 10" is a move and then a line.
            while scanner.hasNumber {
                switch upper {
                case "M":
                    guard let x = scanner.number(), let y = scanner.number() else { return path }
                    let p = point(x, y)
                    if first { path.move(to: p); start = p } else { path.addLine(to: p) }
                    current = p; lastCubicControl = nil
                case "L":
                    guard let x = scanner.number(), let y = scanner.number() else { return path }
                    current = point(x, y); path.addLine(to: current); lastCubicControl = nil
                case "H":
                    guard let x = scanner.number() else { return path }
                    current = CGPoint(x: relative ? current.x + x : x, y: current.y); path.addLine(to: current); lastCubicControl = nil
                case "V":
                    guard let y = scanner.number() else { return path }
                    current = CGPoint(x: current.x, y: relative ? current.y + y : y); path.addLine(to: current); lastCubicControl = nil
                case "C":
                    guard let x1 = scanner.number(), let y1 = scanner.number(), let x2 = scanner.number(), let y2 = scanner.number(),
                          let x = scanner.number(), let y = scanner.number() else { return path }
                    let c1 = point(x1, y1), c2 = point(x2, y2), end = point(x, y)
                    path.addCurve(to: end, control1: c1, control2: c2)
                    current = end; lastCubicControl = c2
                case "S":
                    guard let x2 = scanner.number(), let y2 = scanner.number(), let x = scanner.number(), let y = scanner.number() else { return path }
                    let c1 = lastCubicControl.map { CGPoint(x: 2 * current.x - $0.x, y: 2 * current.y - $0.y) } ?? current
                    let c2 = point(x2, y2), end = point(x, y)
                    path.addCurve(to: end, control1: c1, control2: c2)
                    current = end; lastCubicControl = c2
                case "Q":
                    guard let x1 = scanner.number(), let y1 = scanner.number(), let x = scanner.number(), let y = scanner.number() else { return path }
                    let end = point(x, y)
                    path.addQuadCurve(to: end, control: point(x1, y1))
                    current = end; lastCubicControl = nil
                case "A":
                    guard let rx = scanner.number(), let ry = scanner.number(), let rotation = scanner.number(),
                          let large = scanner.flag(), let sweep = scanner.flag(), let x = scanner.number(), let y = scanner.number() else { return path }
                    let end = point(x, y)
                    addArc(to: path, from: current, to: end, rx: rx, ry: ry, rotation: rotation, large: large, sweep: sweep)
                    current = end; lastCubicControl = nil
                default:
                    return path
                }
                first = false
            }
        }
        return path
    }

    /// The SVG arc is given by its two ends; this finds its centre and draws it as curves.
    private static func addArc(to path: CGMutablePath, from p0: CGPoint, to p1: CGPoint, rx rxIn: Double, ry ryIn: Double,
                               rotation: Double, large: Bool, sweep: Bool) {
        var rx = abs(rxIn), ry = abs(ryIn)
        guard p0 != p1 else { return }
        guard rx > 0, ry > 0 else { path.addLine(to: p1); return }
        let phi = rotation * .pi / 180
        let cosPhi = cos(phi), sinPhi = sin(phi)
        let dx = Double(p0.x - p1.x) / 2, dy = Double(p0.y - p1.y) / 2
        let x1 = cosPhi * dx + sinPhi * dy, y1 = -sinPhi * dx + cosPhi * dy
        let lambda = (x1 * x1) / (rx * rx) + (y1 * y1) / (ry * ry)
        if lambda > 1 { rx *= lambda.squareRoot(); ry *= lambda.squareRoot() }
        let numerator = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
        let denominator = rx * rx * y1 * y1 + ry * ry * x1 * x1
        var factor = denominator == 0 ? 0 : (max(numerator, 0) / denominator).squareRoot()
        if large == sweep { factor = -factor }
        let cxp = factor * rx * y1 / ry, cyp = -factor * ry * x1 / rx
        let cx = cosPhi * cxp - sinPhi * cyp + Double(p0.x + p1.x) / 2
        let cy = sinPhi * cxp + cosPhi * cyp + Double(p0.y + p1.y) / 2
        func angle(_ ux: Double, _ uy: Double, _ vx: Double, _ vy: Double) -> Double { atan2(ux * vy - uy * vx, ux * vx + uy * vy) }
        let theta1 = angle(1, 0, (x1 - cxp) / rx, (y1 - cyp) / ry)
        var delta = angle((x1 - cxp) / rx, (y1 - cyp) / ry, (-x1 - cxp) / rx, (-y1 - cyp) / ry)
        if !sweep && delta > 0 { delta -= 2 * .pi } else if sweep && delta < 0 { delta += 2 * .pi }
        let segments = max(1, Int((abs(delta) / (.pi / 2)).rounded(.up)))
        let step = delta / Double(segments)
        let t = 4.0 / 3.0 * tan(step / 4)
        var a = theta1
        func map(_ x: Double, _ y: Double) -> CGPoint {
            CGPoint(x: cosPhi * rx * x - sinPhi * ry * y + cx, y: sinPhi * rx * x + cosPhi * ry * y + cy)
        }
        for _ in 0..<segments {
            let b = a + step
            path.addCurve(to: map(cos(b), sin(b)),
                          control1: map(cos(a) - t * sin(a), sin(a) + t * cos(a)),
                          control2: map(cos(b) + t * sin(b), sin(b) - t * cos(b)))
            a = b
        }
    }

    private struct Scanner {
        private let chars: [Character]
        private var index = 0
        init(_ text: String) { chars = Array(text) }

        private mutating func skipSeparators() {
            while index < chars.count, chars[index] == " " || chars[index] == "," || chars[index] == "\n" || chars[index] == "\t" { index += 1 }
        }

        var hasNumber: Bool {
            var copy = self
            copy.skipSeparators()
            guard copy.index < copy.chars.count else { return false }
            let c = copy.chars[copy.index]
            return c.isNumber || c == "-" || c == "+" || c == "."
        }

        mutating func nextCommand() -> Character? {
            skipSeparators()
            while index < chars.count, !chars[index].isLetter { index += 1 }
            guard index < chars.count else { return nil }
            defer { index += 1 }
            return chars[index]
        }

        /// Arc flags are single digits and may be written with no space after them ("a8 8 0 100 16").
        mutating func flag() -> Bool? {
            skipSeparators()
            guard index < chars.count, chars[index] == "0" || chars[index] == "1" else { return nil }
            defer { index += 1 }
            return chars[index] == "1"
        }

        mutating func number() -> Double? {
            skipSeparators()
            let begin = index
            if index < chars.count, chars[index] == "-" || chars[index] == "+" { index += 1 }
            var seenDot = false, seenDigit = false
            while index < chars.count {
                let c = chars[index]
                if c.isNumber { seenDigit = true; index += 1 }
                else if c == ".", !seenDot { seenDot = true; index += 1 }
                else { break }
            }
            guard seenDigit else { index = begin; return nil }
            return Double(String(chars[begin..<index]))
        }
    }
}
