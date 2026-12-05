import AppKit
import CoreModels
import EditorEngine
import Testing
@testable import EditorUI

@MainActor
@Suite struct AnnotationUpgradeTests {
    private func settle() async { try? await Task.sleep(nanoseconds: 800_000_000) }

    @Test func theEraseToolIsInTheRedactTabAndDragsOutARegion() {
        #expect(EditorToolRegistry.tab(containing: "erase") == .redact)
        let d = ToolDriver()
        d.use("erase")
        d.drag(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 260, y: 160))
        let shape = d.annotations.first?.shape as? SmartEraseShape
        #expect(shape?.rect == CGRect(x: 100, y: 100, width: 160, height: 60))
        #expect(d.doc.undoNames.last == "Add Erase")
        d.doc.undo()
        #expect(d.annotations.isEmpty)
    }

    @Test func eraseShortcutIsUniqueAcrossTools() {
        let keys = EditorToolRegistry.descriptors.map(\.key).filter { !$0.isEmpty }
        #expect(Set(keys).count == keys.count, "two tools share a shortcut")
    }

    @Test func textLooksReachASelectedTextBoxAsOneUndoStep() async {
        let d = ToolDriver()
        let style = EditorToolRegistry.text.defaultStyle
        d.doc.addAnnotation(Annotation(shape: TextShape(rect: CGRect(x: 100, y: 100, width: 300, height: 80), text: "Hello"), style: style))
        d.doc.selectAnnotations([d.doc.annotations[0].id])
        d.vc.optionsModelForTests.edit { $0.underline = true; $0.textShadow = true; $0.textOutlineWidth = 3; $0.letterSpacing = 4 }
        await settle()
        let after = d.annotations[0].style
        #expect(after.underline && after.textShadow && after.textOutlineWidth == 3 && after.letterSpacing == 4)
        #expect(d.doc.undoNames.last == "Change Style")
        d.doc.undo()
        #expect(!d.annotations[0].style.underline && d.annotations[0].style.letterSpacing == 0)
    }

    @Test func theTextToolOffersTheNewControls() {
        let offered = Set(EditorToolRegistry.text.styleProperties)
        for property in [StyleProperty.underline, .strikethrough, .textOutline, .textShadow, .lineSpacing, .letterSpacing] {
            #expect(offered.contains(property), "\(property)")
        }
    }

    @Test func aCurveSelectsLikeALineAndOffersTheLineOptions() {
        let props = EditorToolRegistry.properties(forShapeTypes: ["curve"])
        #expect(props.properties.contains(.endHead) && props.properties.contains(.width))
    }

    @Test func hideTextAndTheBrushCanErase() {
        // The redaction modes are one list shared by the brush, Hide Text and Auto-redact.
        #expect(RedactionMode.allCases.contains(.erase))
        let plan = RedactionPlan.annotations(for: [], mode: .erase, strengthLevel: 1, cover: .black)
        #expect(plan.isEmpty)
    }

    @Test func theCurvedArrowToolIsOnTheRibbonAndDrawsABentArrowInOneDrag() throws {
        #expect(EditorToolRegistry.tab(containing: "curvedArrow") == .annotate)
        let d = ToolDriver()
        d.use("curvedArrow")
        d.drag(from: CGPoint(x: 200, y: 400), to: CGPoint(x: 600, y: 400))
        let curve = try #require(d.annotations.first?.shape as? CurvedLineShape)
        #expect(curve.points.count == 3)
        #expect(curve.points.first == CGPoint(x: 200, y: 400) && curve.points.last == CGPoint(x: 600, y: 400))
        #expect(abs(curve.points[1].y - 400) > 40, "the middle point is pushed to the side, so it is bent from the start")
        #expect(d.annotations[0].style.endHead == .filled, "it is an arrow")
        #expect(d.doc.undoNames.last == "Add Curved Line")
        // the middle point can be dragged to reshape it
        d.use("pointer")
        d.drag(from: curve.points[1], to: CGPoint(x: curve.points[1].x, y: curve.points[1].y - 80))
        #expect((d.annotations[0].shape as? CurvedLineShape)?.points[1].y == curve.points[1].y - 80)
    }

    @Test func aBentLineHasTheRightShapeForAnyDirection() {
        for (a, b) in [(CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0)), (CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 100)), (CGPoint(x: 50, y: 50), CGPoint(x: 10, y: 20))] {
            let curve = CurvedLineShape.bent(from: a, to: b)
            #expect(curve.points.count == 3 && curve.points[0] == a && curve.points[2] == b)
            let chord = hypot(b.x - a.x, b.y - a.y)
            let mid = curve.points[1]
            let offset = hypot(mid.x - (a.x + b.x) / 2, mid.y - (a.y + b.y) / 2)
            #expect(abs(offset - chord * 0.2) < 1.5, "pushed sideways by a fifth of the length")
        }
        #expect(CurvedLineShape.bent(from: .zero, to: .zero).points.count == 3, "a click does not break it")
    }
}
