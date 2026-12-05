import AppKit
import CoreModels
import EditorEngine
import Testing
@testable import EditorUI

@MainActor
@Suite struct CurvedLineToolTests {
    private func setup() -> (EditorDocument, PointerTool, ToolContext) {
        let doc = EditorDocument(original: UXSnapshotTests.sampleImage(), title: "t")
        doc.addAnnotation(Annotation(shape: LineShape(start: CGPoint(x: 100, y: 200), end: CGPoint(x: 500, y: 200)), style: EditorToolRegistry.arrow.defaultStyle))
        var context = ToolContext(document: doc, zoom: 1, style: .default)
        context.clickCount = 1
        return (doc, PointerTool(), context)
    }

    private func doubleClick(_ tool: PointerTool, _ context: ToolContext, at p: CGPoint, dragTo q: CGPoint? = nil) {
        var c = context; c.clickCount = 2
        tool.mouseDown(at: p, context: c)
        if let q { tool.mouseDragged(to: q, context: c) }
        tool.mouseUp(at: q ?? p, context: c)
    }

    @Test func doubleClickAndDragBendsALineIntoACurveInOneUndoStep() throws {
        let (doc, tool, context) = setup()
        doc.selectAnnotations([doc.annotations[0].id])
        let before = doc.undoNames.count
        doubleClick(tool, context, at: CGPoint(x: 300, y: 200), dragTo: CGPoint(x: 300, y: 120))
        let curve = try #require(doc.annotations[0].shape as? CurvedLineShape)
        #expect(curve.points == [CGPoint(x: 100, y: 200), CGPoint(x: 300, y: 120), CGPoint(x: 500, y: 200)])
        #expect(doc.undoNames.count == before + 1)
        #expect(doc.undoNames.last == "Add Point")
        doc.undo()
        #expect(doc.annotations[0].shape is LineShape)
        #expect((doc.annotations[0].shape as? LineShape)?.end == CGPoint(x: 500, y: 200))
        doc.redo()
        #expect(doc.annotations[0].shape is CurvedLineShape)
    }

    @Test func doubleClickingAPointRemovesItAndTwoPointsBecomeALineAgain() throws {
        let (doc, tool, context) = setup()
        doc.selectAnnotations([doc.annotations[0].id])
        doubleClick(tool, context, at: CGPoint(x: 300, y: 200), dragTo: CGPoint(x: 300, y: 120))
        doc.selectAnnotations([doc.annotations[0].id])
        doubleClick(tool, context, at: CGPoint(x: 300, y: 120))
        #expect(doc.annotations[0].shape is LineShape)
        #expect(doc.undoNames.last == "Remove Point")
    }

    @Test func aSingleClickStillOnlySelectsAndAPlainDragStillMoves() {
        let (doc, tool, context) = setup()
        tool.mouseDown(at: CGPoint(x: 300, y: 200), context: context)
        tool.mouseUp(at: CGPoint(x: 300, y: 200), context: context)
        #expect(doc.annotations[0].shape is LineShape)
        tool.mouseDown(at: CGPoint(x: 300, y: 200), context: context)
        tool.mouseDragged(to: CGPoint(x: 300, y: 250), context: context)
        tool.mouseUp(at: CGPoint(x: 300, y: 250), context: context)
        #expect((doc.annotations[0].shape as? LineShape)?.start == CGPoint(x: 100, y: 250))
    }

    @Test func theSettingTurnsItOff() {
        let (doc, tool, context) = setup()
        var off = context
        off.curvedLines = false
        doubleClick(tool, off, at: CGPoint(x: 300, y: 200), dragTo: CGPoint(x: 300, y: 120))
        #expect(!doc.annotations.contains { $0.shape is CurvedLineShape })
    }

    @Test func aCurveKeepsEditingLikeAnyLine() throws {
        let (doc, tool, context) = setup()
        doc.selectAnnotations([doc.annotations[0].id])
        doubleClick(tool, context, at: CGPoint(x: 300, y: 200), dragTo: CGPoint(x: 300, y: 120))
        doc.selectAnnotations([doc.annotations[0].id])
        // drag an end point
        tool.mouseDown(at: CGPoint(x: 500, y: 200), context: context)
        tool.mouseDragged(to: CGPoint(x: 540, y: 260), context: context)
        tool.mouseUp(at: CGPoint(x: 540, y: 260), context: context)
        let curve = try #require(doc.annotations[0].shape as? CurvedLineShape)
        #expect(curve.points.last == CGPoint(x: 540, y: 260))
        #expect(curve.points.count == 3)
    }
}
