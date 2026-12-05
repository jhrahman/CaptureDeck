import CoreGraphics
import CoreModels
import Foundation
import Testing
@testable import EditorEngine

private let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

/// A picture made pixel by pixel from `color(x, y)` (row 0 is the top).
private func picture(_ w: Int, _ h: Int, _ color: (Int, Int) -> (UInt8, UInt8, UInt8)) -> CGImage {
    var data = [UInt8](repeating: 255, count: w * h * 4)
    for y in 0..<h { for x in 0..<w {
        let (r, g, b) = color(x, y)
        let i = (y * w + x) * 4
        data[i] = r; data[i + 1] = g; data[i + 2] = b
    } }
    let ctx = CGContext(data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    return ctx.makeImage()!
}

private func sample(_ image: CGImage, _ x: Int, _ y: Int) -> [Int] {
    let w = image.width, h = image.height
    var data = [UInt8](repeating: 0, count: w * h * 4)
    let ctx = CGContext(data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    let i = (y * w + x) * 4
    return [Int(data[i]), Int(data[i + 1]), Int(data[i + 2])]
}

private func near(_ a: [Int], _ b: [Int], _ tolerance: Int) -> Bool { zip(a, b).allSatisfy { abs($0 - $1) <= tolerance } }

@Suite struct SmartEraseTests {
    /// Dark "text" blocks on a flat cream background.
    private func flatWithText() -> CGImage {
        picture(200, 100) { x, y in (60...140).contains(x) && (40...58).contains(y) && (x / 6) % 2 == 0 ? (20, 20, 20) : (240, 235, 220) }
    }

    @Test func erasingTextOnAFlatBackgroundLeavesTheBackground() throws {
        let image = flatWithText()
        let region = CGRect(x: 50, y: 30, width: 100, height: 40)
        let filled = try #require(SmartFill.fill(image, rect: region))
        #expect(filled.width == 100 && filled.height == 40)
        for (x, y) in [(10, 10), (50, 20), (90, 30), (30, 15), (70, 25)] {
            #expect(near(sample(filled, x, y), [240, 235, 220], 3), "pixel \(x),\(y) is background")
        }
    }

    @Test func aGradientBackgroundKeepsItsGradient() throws {
        // Horizontal gradient 40...200 with a dark smudge in the middle.
        let image = picture(200, 100) { x, y in
            let v = UInt8(40 + x * 160 / 199)
            return (70...130).contains(x) && (30...60).contains(y) ? (0, 0, 0) : (v, v, v)
        }
        let filled = try #require(SmartFill.fill(image, rect: CGRect(x: 60, y: 20, width: 80, height: 50)))
        for (x, y) in [(5, 5), (40, 25), (70, 45), (15, 30)] {
            let expected = 40 + (60 + x) * 160 / 199
            #expect(near(sample(filled, x, y), [expected, expected, expected], 5), "gradient continues at \(x),\(y)")
        }
    }

    @Test func aVerticalGradientAndATintedOneWorkToo() throws {
        let image = picture(160, 120) { x, y in
            let t = Double(y) / 119
            let c = (UInt8(30 + 100 * t), UInt8(60 + 120 * t), UInt8(200 - 80 * t))
            return (50...100).contains(x) && (40...80).contains(y) ? (255, 0, 0) : c
        }
        let filled = try #require(SmartFill.fill(image, rect: CGRect(x: 45, y: 35, width: 60, height: 50)))
        let y = 25, expectedRow = 35 + y
        let t = Double(expectedRow) / 119
        #expect(near(sample(filled, 30, y), [Int(30 + 100 * t), Int(60 + 120 * t), Int(200 - 80 * t)], 6))
    }

    @Test func aSpeckOnTheEdgeOfTheRegionDoesNotSmearIn() throws {
        // One stray dark pixel just outside the region's top edge (the end of a letter).
        let image = picture(120, 80) { x, y in x == 60 && y == 19 ? (0, 0, 0) : (230, 230, 230) }
        let filled = try #require(SmartFill.fill(image, rect: CGRect(x: 40, y: 20, width: 80, height: 40)))
        #expect(near(sample(filled, 20, 5), [230, 230, 230], 4))
        #expect(near(sample(filled, 20, 20), [230, 230, 230], 4))
    }

    @Test func aRegionAtTheEdgeOfThePictureStillWorks() throws {
        let image = flatWithText()
        for rect in [CGRect(x: 0, y: 0, width: 60, height: 30), CGRect(x: 150, y: 70, width: 50, height: 30), CGRect(x: 0, y: 30, width: 200, height: 40)] {
            let filled = try #require(SmartFill.fill(image, rect: rect), "\(rect)")
            #expect(near(sample(filled, filled.width / 2, filled.height / 2), [240, 235, 220], 6))
        }
    }

    @Test func theWholePictureFallsBackToItsAverage() throws {
        let image = picture(40, 30) { _, _ in (100, 150, 200) }
        let filled = try #require(SmartFill.fill(image, rect: CGRect(x: 0, y: 0, width: 40, height: 30)))
        #expect(near(sample(filled, 20, 15), [100, 150, 200], 2))
    }

    @Test func aRectangleOutsideThePictureGivesNothing() {
        #expect(SmartFill.fill(flatWithText(), rect: CGRect(x: 500, y: 500, width: 20, height: 20)) == nil)
        #expect(SmartFill.fill(flatWithText(), rect: CGRect(x: 10, y: 10, width: 0, height: 0)) == nil)
    }

    @Test func theShapeErasesInsideAndLeavesTheRest() throws {
        let image = flatWithText()
        let erase = Annotation(shape: SmartEraseShape(rect: CGRect(x: 50, y: 30, width: 100, height: 40)), style: .default)
        let out = try #require(AnnotationRenderer.render([erase], onto: image))
        #expect(near(sample(out, 62, 45), [240, 235, 220], 3), "text is gone")
        #expect(sample(image, 62, 45)[0] < 40, "the original does have text there")
        #expect(near(sample(out, 10, 10), sample(image, 10, 10), 0), "outside is untouched")
    }

    @Test func eraseWorksAsACoverForTheRedactBrush() throws {
        let image = flatWithText()
        var style = AnnotationStyle(strokeColor: .black, lineWidth: 30, redaction: .erase)
        style.strength = 12
        let brush = Annotation(shape: RedactBrushShape(points: [CGPoint(x: 60, y: 49), CGPoint(x: 140, y: 49)]), style: style)
        let out = try #require(AnnotationRenderer.render([brush], onto: image))
        #expect(sample(image, 62, 45)[0] < 40, "the original has text under the stroke")
        #expect(near(sample(out, 62, 45), [240, 235, 220], 3))
        #expect(near(sample(out, 100, 49), [240, 235, 220], 3))
    }

    @Test func itSurvivesSavingAndMoving() throws {
        let shape = SmartEraseShape(rect: CGRect(x: 5, y: 6, width: 30, height: 20))
        let back = Annotation(record: try Annotation(shape: shape, style: .default).record())
        #expect((back.shape as? SmartEraseShape) == shape)
        #expect((shape.applying(CGAffineTransform(translationX: 10, y: 0)) as? SmartEraseShape)?.rect.minX == 15)
        #expect(!shape.supportsRotation)
    }

    @Test func aTypicalRegionIsFastEnoughToDragLive() {
        let image = picture(1200, 800) { x, _ in UInt8(50 + x / 8) == 0 ? (0, 0, 0) : (UInt8(50 + x / 8), 120, 200) }
        _ = SmartFill.fill(image, rect: CGRect(x: 10, y: 10, width: 20, height: 20))     // warm up
        let start = Date()
        _ = SmartFill.fill(image, rect: CGRect(x: 300, y: 200, width: 400, height: 200))
        #expect(Date().timeIntervalSince(start) < 0.25, "400 × 200 should fill in a fraction of a second")
    }
}
