import CoreGraphics
import CoreModels
import Foundation
import Testing
@testable import EditorEngine

private let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

private func canvas(_ draw: (CGContext) -> Void) -> [UInt8] {
    let w = 200, h = 120
    var data = [UInt8](repeating: 255, count: w * h * 4)
    let ctx = CGContext(data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 1, y: -1)               // y grows downward, like the editor
    draw(ctx)
    return data
}

private func dark(_ data: [UInt8], _ x: Int, _ y: Int, radius: Int = 2) -> Bool {
    for dy in -radius...radius { for dx in -radius...radius {
        let i = ((y + dy) * 200 + (x + dx)) * 4
        if data[i] < 100 { return true }
    } }
    return false
}

@Suite struct CurvedLineTests {
    private let style = AnnotationStyle(strokeColor: RGBAColor(red: 0, green: 0, blue: 0), lineWidth: 4, endHead: .filled)

    @Test func addingAPointToALineMakesACurveThroughThreePoints() {
        let curve = CurvedLineShape(line: LineShape(start: CGPoint(x: 20, y: 60), end: CGPoint(x: 180, y: 60)), adding: CGPoint(x: 100, y: 20))
        #expect(curve.points == [CGPoint(x: 20, y: 60), CGPoint(x: 100, y: 20), CGPoint(x: 180, y: 60)])
    }

    @Test func theCurvePassesThroughItsPointsAndBendsBetweenThem() {
        let curve = CurvedLineShape(points: [CGPoint(x: 20, y: 60), CGPoint(x: 100, y: 20), CGPoint(x: 180, y: 60)])
        let pixels = canvas { curve.draw(in: $0, style: style) }
        #expect(dark(pixels, 100, 20))                      // the middle point is on the line
        #expect(dark(pixels, 20, 60))
        #expect(!dark(pixels, 100, 60, radius: 4))          // it is not a straight line along y = 60
    }

    @Test func theArrowHeadFollowsTheCurveDirection() {
        // The curve arrives at the end heading straight down, so the head is wide there and not along the x axis.
        let curve = CurvedLineShape(points: [CGPoint(x: 40, y: 20), CGPoint(x: 120, y: 20), CGPoint(x: 120, y: 100)])
        let pixels = canvas { curve.draw(in: $0, style: style) }
        #expect(dark(pixels, 120, 99, radius: 1))
        #expect(dark(pixels, 125, 90, radius: 1) || dark(pixels, 115, 90, radius: 1), "the head spreads sideways of a downward line")
    }

    @Test func hitTestFollowsTheCurveNotTheChord() {
        let curve = CurvedLineShape(points: [CGPoint(x: 20, y: 60), CGPoint(x: 100, y: 20), CGPoint(x: 180, y: 60)])
        #expect(curve.hitTest(CGPoint(x: 100, y: 21), style: style, tolerance: 3))
        #expect(!curve.hitTest(CGPoint(x: 100, y: 60), style: style, tolerance: 3))
    }

    @Test func boundsCoverTheWholeCurve() {
        let curve = CurvedLineShape(points: [CGPoint(x: 20, y: 60), CGPoint(x: 100, y: 5), CGPoint(x: 180, y: 60)])
        #expect(curve.geometryBounds.minY <= 5.5 && curve.geometryBounds.minX <= 20.5 && curve.geometryBounds.maxX >= 179.5)
    }

    @Test func eachPointIsAHandleAndCanMove() {
        let curve = CurvedLineShape(points: [CGPoint(x: 0, y: 0), CGPoint(x: 50, y: 50), CGPoint(x: 100, y: 0)])
        #expect(curve.extraHandles.count == 3)
        #expect(curve.handlesReplaceBounds)
        let moved = curve.movingHandle(1, to: CGPoint(x: 50, y: 80)) as? CurvedLineShape
        #expect(moved?.points[1] == CGPoint(x: 50, y: 80))
        #expect((curve.movingHandle(9, to: .zero) as? CurvedLineShape) == curve)
    }

    @Test func removingPointsEndsAsAStraightLine() throws {
        let four = CurvedLineShape(points: [CGPoint(x: 0, y: 0), CGPoint(x: 30, y: 10), CGPoint(x: 60, y: 0), CGPoint(x: 90, y: 20)])
        let three = try #require(four.removing(1))
        #expect(three.points.count == 3)
        let two = try #require(three.removing(1))
        #expect(two.points.count == 2)
        #expect(two.removing(0) == nil, "two points are the least")
        #expect(four.straightened == LineShape(start: CGPoint(x: 0, y: 0), end: CGPoint(x: 90, y: 20)))
    }

    @Test func afterRemovingGivesALineWhenOnlyTheEndsRemain() {
        let three = CurvedLineShape(points: [CGPoint(x: 0, y: 0), CGPoint(x: 50, y: 30), CGPoint(x: 100, y: 0)])
        #expect(three.afterRemoving(1) is LineShape)
        let four = CurvedLineShape(points: [CGPoint(x: 0, y: 0), CGPoint(x: 30, y: 10), CGPoint(x: 60, y: 0), CGPoint(x: 90, y: 20)])
        #expect(four.afterRemoving(1) is CurvedLineShape)
    }

    @Test func aNewPointGoesIntoTheNearestPiece() {
        let curve = CurvedLineShape(points: [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0), CGPoint(x: 200, y: 0)])
        #expect(curve.adding(CGPoint(x: 150, y: 3)).points[2] == CGPoint(x: 150, y: 3))
        #expect(curve.adding(CGPoint(x: 40, y: 3)).points[1] == CGPoint(x: 40, y: 3))
    }

    @Test func reversedSwapsTheEnds() {
        let curve = CurvedLineShape(points: [CGPoint(x: 0, y: 0), CGPoint(x: 50, y: 30), CGPoint(x: 100, y: 0)])
        #expect(curve.reversed.points == curve.points.reversed())
    }

    @Test func movesWithThePictureAndSurvivesSaving() throws {
        let curve = CurvedLineShape(points: [CGPoint(x: 0, y: 0), CGPoint(x: 50, y: 30), CGPoint(x: 100, y: 0)])
        let moved = curve.applying(CGAffineTransform(translationX: 10, y: 5)) as? CurvedLineShape
        #expect(moved?.points.first == CGPoint(x: 10, y: 5))
        let annotation = Annotation(shape: curve, style: style)
        let restored = Annotation(record: try annotation.record())
        #expect((restored.shape as? CurvedLineShape) == curve)
        #expect(restored.shape.shapeType == "curve")
    }

    @Test func aFileWithFewerPointsStillDraws() {
        #expect(CurvedLineShape(points: [CGPoint(x: 3, y: 3)]).points.count == 2)
        #expect(CurvedLineShape(points: []).points.count == 2)
    }
}
