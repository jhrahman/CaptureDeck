import CoreGraphics
import CoreModels
import Foundation
import Testing
@testable import EditorEngine

/// A shape drawn on a grey 200 x 100 picture, as pixels (RGBA, y up).
private func pixels(_ shape: any AnnotationShape, _ style: AnnotationStyle) -> [UInt8] {
    var data = [UInt8](repeating: 128, count: 200 * 100 * 4)
    let context = CGContext(data: &data, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 800, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    shape.draw(in: context, style: style)
    return data
}

private func colour(_ data: [UInt8], x: Int, y: Int) -> (r: Int, g: Int, b: Int) {
    let i = (y * 200 + x) * 4
    return (Int(data[i]), Int(data[i + 1]), Int(data[i + 2]))
}

struct SketchyAndOutlineTests {
    private let red = AnnotationStyle(strokeColor: RGBAColor(red: 1, green: 0, blue: 0), lineWidth: 6)
    private let line = LineShape(start: CGPoint(x: 20, y: 50), end: CGPoint(x: 180, y: 50))

    @Test func anOutlineAddsABandOfItsColourAroundALineAndNothingWithoutOne() {
        var haloed = red
        haloed.outlineWidth = 4; haloed.outlineColor = RGBAColor(red: 1, green: 1, blue: 1)
        let plain = pixels(line, red), banded = pixels(line, haloed)
        #expect(colour(plain, x: 100, y: 56) == (128, 128, 128))                 // 6 px above the line's middle: untouched
        let band = colour(banded, x: 100, y: 56)
        #expect(band.r > 240 && band.g > 240 && band.b > 240)                    // a white band there now
        let core = colour(banded, x: 100, y: 50)
        #expect(core.r > 240 && core.g < 30 && core.b < 30)                      // the red line itself on top
        #expect(colour(banded, x: 100, y: 62) == (128, 128, 128))                // and no further than the band
    }

    @Test func anOutlineAlsoHugsRectanglesAndEllipsesWithoutTouchingTheirFill() {
        var style = red
        style.outlineWidth = 3; style.outlineColor = RGBAColor(red: 0, green: 0, blue: 1)
        for shape in [RectangleShape(rect: CGRect(x: 40, y: 20, width: 120, height: 60)) as any AnnotationShape, EllipseShape(rect: CGRect(x: 40, y: 20, width: 120, height: 60))] {
            let data = pixels(shape, style)
            let outside = colour(data, x: 100, y: 80 + 3 + 1)
            #expect(outside.b > 200 && outside.r < 60, "a blue band just outside the top edge")
            #expect(colour(data, x: 100, y: 50) == (128, 128, 128))                // the inside is not filled by the band
        }
    }

    @Test func aSketchyLineIsNotStraightButAlwaysTheSameAndKeepsItsEnds() {
        var sketchy = red
        sketchy.sketchy = true
        let a = pixels(line, sketchy), b = pixels(line, sketchy), straight = pixels(line, red)
        #expect(a == b, "drawn twice, it looks the same")
        #expect(a != straight)
        // Near both ends it is still where the line was drawn; somewhere along it, it bows off the straight line.
        #expect(colour(a, x: 24, y: 50).g < 60 && colour(a, x: 176, y: 50).g < 60)
        var bowed = false
        for x in 60...140 where colour(straight, x: x, y: 56) == (128, 128, 128) && colour(a, x: x, y: 56).g < 100 { bowed = true; break }
        for x in 60...140 where colour(straight, x: x, y: 44) == (128, 128, 128) && colour(a, x: x, y: 44).g < 100 { bowed = true; break }
        #expect(bowed)
    }

    @Test func anArrowKeepsItsHeadWhenSketchyOrOutlined() {
        var style = red
        style.endHead = .filled; style.sketchy = true; style.outlineWidth = 2
        let data = pixels(line, style)
        #expect(colour(data, x: 178, y: 50).g < 60, "the head is at the tip")
        #expect(colour(data, x: 170, y: 56).g < 100 || colour(data, x: 170, y: 44).g < 100, "and is wider than the shaft")
    }

    @Test func olderFilesLoadWithTheNewLooksOff() throws {
        let old = #"{"strokeColor":{"red":1,"green":0,"blue":0,"alpha":1},"lineWidth":4}"#
        let style = try JSONDecoder().decode(AnnotationStyle.self, from: Data(old.utf8))
        #expect(!style.sketchy && style.outlineWidth == 0)
        var made = AnnotationStyle.default
        made.sketchy = true; made.outlineWidth = 3
        #expect(try JSONDecoder().decode(AnnotationStyle.self, from: try JSONEncoder().encode(made)) == made)
    }
}
