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
}
