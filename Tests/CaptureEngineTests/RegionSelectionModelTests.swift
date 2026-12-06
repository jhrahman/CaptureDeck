import CoreGraphics
import Testing
@testable import CaptureEngine

struct RegionSelectionModelTests {
    private let bounds = CGRect(x: 0, y: 0, width: 1000, height: 600)

    @Test func dragProducesNormalizedRectInAnyDirection() {
        var m = RegionSelectionModel(bounds: bounds)
        m.begin(at: CGPoint(x: 300, y: 200))
        m.drag(to: CGPoint(x: 100, y: 50))   // up and to the left
        #expect(m.selection == CGRect(x: 100, y: 50, width: 200, height: 150))
        #expect(m.end(at: CGPoint(x: 100, y: 50)) == CGRect(x: 100, y: 50, width: 200, height: 150))
        #expect(m.phase == .idle)
    }

    @Test func selectionIsClampedToDisplay() {
        var m = RegionSelectionModel(bounds: bounds)
        m.begin(at: CGPoint(x: 900, y: 500))
        let r = m.end(at: CGPoint(x: 5000, y: -300))
        #expect(r == CGRect(x: 900, y: 0, width: 100, height: 500))
    }

    @Test func clickWithoutDragIsNotASelection() {
        var m = RegionSelectionModel(bounds: bounds)
        m.begin(at: CGPoint(x: 10, y: 10))
        #expect(m.end(at: CGPoint(x: 10, y: 10)) == nil)
        #expect(m.phase == .idle)
    }

    @Test func fractionalPointsRoundOutToWholePoints() {
        var m = RegionSelectionModel(bounds: bounds)
        m.begin(at: CGPoint(x: 10.4, y: 10.4))
        let r = m.end(at: CGPoint(x: 20.6, y: 20.6))
        #expect(r == CGRect(x: 10, y: 10, width: 11, height: 11))
    }

    @Test func tabSwitchesWhichCornerFollowsTheMouse() {
        var m = RegionSelectionModel(bounds: bounds)
        m.begin(at: CGPoint(x: 100, y: 100))
        m.drag(to: CGPoint(x: 200, y: 180))
        m.switchCorner()                        // now (200,180) is fixed, (100,100) follows
        m.drag(to: CGPoint(x: 50, y: 60))
        #expect(m.selection == CGRect(x: 50, y: 60, width: 150, height: 120))
    }

    @Test func arrowNudgesSurviveSubsequentMouseMoves() {
        var m = RegionSelectionModel(bounds: bounds)
        m.begin(at: CGPoint(x: 100, y: 100))
        m.drag(to: CGPoint(x: 200, y: 200))
        m.nudge(dx: 1, dy: 0)
        #expect(m.selection == CGRect(x: 100, y: 100, width: 101, height: 100))
        m.drag(to: CGPoint(x: 200, y: 200))     // mouse reports the same spot
        #expect(m.selection == CGRect(x: 100, y: 100, width: 101, height: 100))
    }

    @Test func returnConfirmsCurrentSelection() {
        var m = RegionSelectionModel(bounds: bounds)
        m.begin(at: CGPoint(x: 0, y: 0))
        m.drag(to: CGPoint(x: 40, y: 30))
        #expect(m.confirm() == CGRect(x: 0, y: 0, width: 40, height: 30))
    }

    @Test func resetReturnsToIdle() {
        var m = RegionSelectionModel(bounds: bounds)
        m.begin(at: CGPoint(x: 5, y: 5))
        m.reset()
        #expect(m.selection == nil)
        #expect(m.confirm() == nil)
    }
}

struct RegionAdjustingTests {
    private let bounds = CGRect(x: 0, y: 0, width: 1000, height: 600)

    private func adjusting(_ rect: CGRect = CGRect(x: 200, y: 100, width: 300, height: 200)) -> RegionSelectionModel {
        var m = RegionSelectionModel(bounds: bounds)
        m.restore(rect)
        return m
    }

    @Test func releasingKeepsTheSelectionToAdjustAndTooSmallOnesAreDropped() {
        var m = RegionSelectionModel(bounds: bounds)
        m.begin(at: CGPoint(x: 100, y: 100)); m.drag(to: CGPoint(x: 300, y: 250))
        #expect(m.endToAdjust(at: CGPoint(x: 300, y: 250)) && m.phase == .adjusting && m.selection == CGRect(x: 100, y: 100, width: 200, height: 150))
        var tiny = RegionSelectionModel(bounds: bounds)
        tiny.begin(at: CGPoint(x: 10, y: 10))
        #expect(!tiny.endToAdjust(at: CGPoint(x: 12, y: 11)) && tiny.phase == .idle)
        #expect(m.confirm() == CGRect(x: 100, y: 100, width: 200, height: 150) && m.phase == .idle)
    }

    @Test func eachHandleResizesItsOwnEdgesAndTheInsideMovesWithoutLeavingTheScreen() {
        var m = adjusting()
        #expect(m.handle(at: CGPoint(x: 200, y: 100)) == .topLeft && m.handle(at: CGPoint(x: 500, y: 300)) == .bottomRight)
        #expect(m.handle(at: CGPoint(x: 350, y: 102)) == .top && m.handle(at: CGPoint(x: 498, y: 200)) == .right)
        #expect(m.handle(at: CGPoint(x: 350, y: 200)) == .inside && m.handle(at: CGPoint(x: 700, y: 500)) == nil)
        m.startAdjust(.bottomRight, at: CGPoint(x: 500, y: 300)); m.adjust(to: CGPoint(x: 560, y: 340)); m.endAdjust()
        #expect(m.selection == CGRect(x: 200, y: 100, width: 360, height: 240))
        m.startAdjust(.topLeft, at: CGPoint(x: 200, y: 100)); m.adjust(to: CGPoint(x: 150, y: 80)); m.endAdjust()
        #expect(m.selection == CGRect(x: 150, y: 80, width: 410, height: 260))
        m.startAdjust(.inside, at: CGPoint(x: 300, y: 200)); m.adjust(to: CGPoint(x: 5000, y: 5000)); m.endAdjust()      // dragged far off: stays on screen
        #expect(m.selection?.maxX == 1000 && m.selection?.maxY == 600 && m.selection?.size == CGSize(width: 410, height: 260))
    }

    @Test func aSideCannotCrossTheOppositeOneOrLeaveTheScreen() {
        var m = adjusting()
        m.startAdjust(.right, at: CGPoint(x: 500, y: 200)); m.adjust(to: CGPoint(x: 100, y: 200)); m.endAdjust()          // dragged past the left side
        #expect((m.selection?.width ?? 0) >= RegionSelectionModel.smallest && m.selection?.minX == 200)
        m.startAdjust(.left, at: CGPoint(x: 200, y: 200)); m.adjust(to: CGPoint(x: -400, y: 200)); m.endAdjust()
        #expect(m.selection?.minX == 0)
    }

    @Test func edgesStickToWindowAndScreenEdgesWhenClose() {
        var m = adjusting()
        m.snapX = [640]; m.snapY = [420]
        m.startAdjust(.bottomRight, at: CGPoint(x: 500, y: 300)); m.adjust(to: CGPoint(x: 643, y: 417)); m.endAdjust()    // 140 right, 117 down: near both
        #expect(m.selection?.maxX == 640 && m.selection?.maxY == 420)
        m.startAdjust(.bottomRight, at: CGPoint(x: 640, y: 420)); m.adjust(to: CGPoint(x: 700, y: 480)); m.endAdjust()    // far: free again
        #expect(m.selection?.maxX == 700 && m.selection?.maxY == 480)
        var moving = adjusting()
        moving.snapX = [100]
        moving.startAdjust(.inside, at: CGPoint(x: 300, y: 200)); moving.adjust(to: CGPoint(x: 203, y: 200)); moving.endAdjust()   // left edge 103: sticks to 100
        #expect(moving.selection?.minX == 100)
        var dragging = RegionSelectionModel(bounds: bounds)
        dragging.snapX = [300]; dragging.snapY = [250]
        dragging.begin(at: CGPoint(x: 100, y: 100)); dragging.drag(to: CGPoint(x: 296, y: 254))
        #expect(dragging.selection == CGRect(x: 100, y: 100, width: 200, height: 150))
    }

    @Test func aTypedSizeKeepsTheCornerAndStaysOnScreenAndArrowKeysMoveTheWholeSelection() {
        var m = adjusting()
        m.setSize(width: 640, height: 360)
        #expect(m.selection == CGRect(x: 200, y: 100, width: 640, height: 360))
        m.setSize(width: 5000, height: 2)
        #expect(m.selection?.width == 1000 && (m.selection?.height ?? 0) >= RegionSelectionModel.smallest && m.selection?.minX == 0)
        var n = adjusting()
        n.move(dx: 10, dy: -5); #expect(n.selection == CGRect(x: 210, y: 95, width: 300, height: 200))
        n.move(dx: -9999, dy: -9999); #expect(n.selection?.origin == .zero)
        var off = adjusting(); off.restore(CGRect(x: 2000, y: 2000, width: 50, height: 50))                  // a restored rectangle from a bigger screen is ignored
        #expect(off.selection == CGRect(x: 200, y: 100, width: 300, height: 200))
        n.reset(); #expect(n.phase == .idle && n.selection == nil)
    }
}

struct LastRegionTextTests {
    @Test func aRegionIsRememberedAsTextAndBadTextIsIgnored() {
        let rect = CGRect(x: 120, y: 80, width: 640, height: 360)
        #expect(FixedSizeText.parseRect(FixedSizeText.formatRect(rect)) == rect)
        #expect(FixedSizeText.parseRect("") == nil && FixedSizeText.parseRect("1,2,3") == nil && FixedSizeText.parseRect("0,0,2,2") == nil)
        #expect(FixedSizeText.parseRect("a,b,c,d") == nil && FixedSizeText.parseRect("0,0,99999,10") == nil)
    }
}
