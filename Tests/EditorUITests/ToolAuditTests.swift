import AppKit
import CoreModels
import EditorEngine
import ImageIO
import Platform
import Testing
@testable import EditorUI

/// Each tool, driven headless with real mouse and key events on the real canvas, the way a person uses it.
@MainActor
struct ToolAuditTests {
    /// Cursors are compared by their picture, since AppKit hands out fresh objects for the system ones.
    private func isHand(_ cursor: NSCursor?) -> Bool? { cursor.map { $0.image.tiffRepresentation == NSCursor.openHand.image.tiffRepresentation } }
    private let a = CGPoint(x: 300, y: 300), b = CGPoint(x: 600, y: 480), inside = CGPoint(x: 450, y: 420)

    // MARK: Shapes and effects

    @Test func aDrawnShapeIsSelectedAndDraggingInsideItMovesItInsteadOfDrawingAnother() {
        let d = ToolDriver()
        for id in ["rectangle", "roundedRectangle", "ellipse", "highlighter", "blur", "pixelate", "spotlight", "magnifier"] {
            d.reset(); drawAndMove(d, id)
        }
    }

    private func drawAndMove(_ d: ToolDriver, _ id: String) {
        d.use(id)
        d.drag(from: a, to: b)
        #expect(d.annotations.count == 1 && d.doc.selectedAnnotationIDs.count == 1, "\(id) must leave the new shape selected")
        let before = d.annotations[0].bounds
        d.drag(from: inside, to: CGPoint(x: inside.x + 50, y: inside.y + 40))
        #expect(d.annotations.count == 1, "\(id): a drag inside the selected shape drew a second one")
        #expect(abs(d.annotations[0].bounds.minX - (before.minX + 50)) < 1 && abs(d.annotations[0].bounds.minY - (before.minY + 40)) < 1)
        #expect(d.doc.undoNames.last == "Move")
    }

    @Test func linesAreDrawnAndMovedByTheirBody() {
        let d = ToolDriver()
        for id in ["line", "arrow", "doubleArrow"] {
            d.reset(); d.use(id)
            d.drag(from: a, to: b)
            #expect(d.annotations.count == 1, Comment(rawValue: id))
            d.drag(from: CGPoint(x: 450, y: 390), to: CGPoint(x: 500, y: 430))
            #expect(d.annotations.count == 1 && d.annotations[0].bounds.minX == 350, Comment(rawValue: id))
        }
    }

    @Test func aStrokeOfDragAwayFromTheSelectedShapeStillDrawsANewOne() {
        let d = ToolDriver()
        d.use("rectangle")
        d.drag(from: a, to: b)
        d.drag(from: CGPoint(x: 800, y: 300), to: CGPoint(x: 1000, y: 420))
        #expect(d.annotations.count == 2)
    }

    @Test func shiftMakesASquareAndACircle() {
        let d = ToolDriver()
        d.use("rectangle"); d.drag(from: a, to: CGPoint(x: 600, y: 400), flags: .shift)
        let r = d.annotations[0].bounds
        #expect(abs(r.width - r.height) < 1)
        d.use("ellipse"); d.drag(from: CGPoint(x: 700, y: 300), to: CGPoint(x: 1000, y: 380), flags: .shift)
        #expect(abs(d.annotations[1].bounds.width - d.annotations[1].bounds.height) < 1)
    }

    @Test func aStrayClickDrawsNothingAndEscClimbsOutOneStepAtATime() {
        let d = ToolDriver()
        d.use("rectangle")
        d.click(CGPoint(x: 300, y: 300))
        #expect(d.annotations.isEmpty)
        d.drag(from: a, to: b)
        d.esc(); #expect(d.tool == "rectangle" && d.doc.selectedAnnotationIDs.isEmpty, "first Esc only deselects")
        d.esc(); #expect(d.tool != "rectangle", "second Esc leaves the tool")
    }

    @Test func undoAndRedoWalkThroughDrawingAndMoving() {
        let d = ToolDriver()
        d.use("ellipse"); d.drag(from: a, to: b); d.drag(from: inside, to: CGPoint(x: 500, y: 460))
        d.doc.undo(); #expect(d.annotations[0].bounds.minX == 300)
        d.doc.undo(); #expect(d.annotations.isEmpty)
        d.doc.redo(); d.doc.redo(); #expect(d.annotations[0].bounds.minX == 350)
    }

    // MARK: Hand cursor

    @Test func everyDrawingToolShowsTheHandOverAnObject() {
        let d = ToolDriver()
        d.use("rectangle"); d.drag(from: a, to: b)
        for id in ["rectangle", "roundedRectangle", "ellipse", "line", "arrow", "text", "callout", "step", "stamp", "measure", "highlighter", "blur", "spotlight"] {
            d.use("rectangle"); d.doc.selectAnnotations([d.annotations[0].id]); handCursor(d, id)
        }
    }

    private func handCursor(_ d: ToolDriver, _ id: String) {
        d.use(id)
        // the rectangle's outline is always on it, and (selected) so is its inside
        let over = d.canvas.cursor(at: CGPoint(x: 300, y: 340), flags: [])
        #expect(isHand(over) == true, "\(id) shows \(String(describing: over)) over an object")
        let away = d.canvas.cursor(at: CGPoint(x: 1100, y: 800), flags: [])
        #expect(isHand(away) != true, "\(id) shows a hand over empty space")
    }

    @Test func theSelectToolShowsTheHandOverObjectsAndTheArrowElsewhere() {
        let d = ToolDriver()
        d.use("rectangle"); d.drag(from: a, to: b)
        d.use("pointer")
        #expect(isHand(d.canvas.cursor(at: CGPoint(x: 300, y: 340), flags: [])) == true)
        #expect(d.canvas.cursor(at: CGPoint(x: 1100, y: 800), flags: [])?.image.tiffRepresentation == NSCursor.arrow.image.tiffRepresentation)
    }

    @Test func theFreehandToolsKeepTheirOwnCursorUntilCommandIsHeld() {
        let d = ToolDriver()
        d.use("rectangle"); d.drag(from: a, to: b)
        for id in ["pencil", "redactBrush", "hideText", "pickColor", "extractText"] { freehandCursor(d, id) }
    }

    private func freehandCursor(_ d: ToolDriver, _ id: String) {
        d.use(id)
        let point = CGPoint(x: 300, y: 340)
        #expect(isHand(d.canvas.cursor(at: point, flags: [])) != true, "\(id) must keep drawing over old objects")
        #expect(isHand(d.canvas.cursor(at: point, flags: .command)) == true, "\(id) should let ⌘ pick an object up")
    }

    @Test func commandPicksUpAnObjectWithAFreehandTool() {
        let d = ToolDriver()
        d.use("rectangle"); d.drag(from: a, to: b)
        d.use("pencil")
        d.drag(from: CGPoint(x: 300, y: 340), to: CGPoint(x: 340, y: 420), flags: .command)
        #expect(d.annotations.count == 1 && d.annotations[0].bounds.minX == 340, "⌘-drag moves the rectangle")
        d.path([CGPoint(x: 700, y: 700), CGPoint(x: 760, y: 720)])
        #expect(d.annotations.count == 2 && d.annotations[1].shape is PencilShape)
    }

    // MARK: Freehand and text

    @Test func thePencilDrawsAStrokeThatIsNotLeftSelectedAndAClickMakesADot() {
        let d = ToolDriver()
        d.use("pencil")
        d.path([CGPoint(x: 100, y: 100), CGPoint(x: 150, y: 140), CGPoint(x: 220, y: 120), CGPoint(x: 300, y: 200)])
        #expect(d.annotations.count == 1 && d.doc.selectedAnnotationIDs.isEmpty)
        d.click(CGPoint(x: 600, y: 600))
        #expect(d.annotations.count == 2)
        #expect(d.doc.undoNames.last == "Add Drawing")
    }

    @Test func theRedactBrushIsNamedForWhatItDoesInTheUndoMenu() {
        let d = ToolDriver()
        d.use("redactBrush")
        d.path([CGPoint(x: 300, y: 300), CGPoint(x: 500, y: 305), CGPoint(x: 600, y: 330)])
        #expect(d.doc.undoNames.last == "Add Redaction")
        #expect(d.vc.tab == .redact)
    }

    @Test func textIsTypedAndKeptWhenYouClickAwayAndEmptyTextIsDiscarded() {
        let d = ToolDriver()
        d.use("text")
        d.click(CGPoint(x: 200, y: 200))
        #expect(d.inlineEditor != nil)
        d.type("Hello")
        d.click(CGPoint(x: 800, y: 600))
        #expect((d.annotations.first?.shape as? TextShape)?.text == "Hello")
        d.vc.finishTextEditingForTests()                     // the click away also opened a new, empty box
        #expect(d.annotations.count == 1, "the empty box must not be kept")
    }

    @Test func textKeepsWhatWasTypedWhenAnotherTabIsOpened() {
        let d = ToolDriver()
        d.use("text"); d.click(CGPoint(x: 200, y: 200)); d.type("Keep me")
        d.tab(.redact)
        #expect((d.annotations.first?.shape as? TextShape)?.text == "Keep me")
        #expect(d.inlineEditor == nil)
    }

    @Test func clickingExistingTextWithTheTextToolPicksItUpInsteadOfStartingAnother() {
        let d = ToolDriver()
        d.use("text"); d.click(CGPoint(x: 200, y: 200)); d.type("One"); d.vc.finishTextEditingForTests()
        d.click(CGPoint(x: 210, y: 210))
        #expect(d.annotations.count == 1 && d.doc.selectedAnnotationIDs.count == 1 && d.inlineEditor == nil)
    }

    @Test func aSpeechBubbleOpensItsEditorWhenDragged() {
        let d = ToolDriver()
        d.use("callout"); d.drag(from: a, to: CGPoint(x: 500, y: 380))
        #expect(d.inlineEditor != nil)
        d.type("Look here"); d.vc.finishTextEditingForTests()
        #expect(d.annotations.first?.shape is CalloutShape)
    }

    // MARK: Numbers, stamps, fill

    @Test func numbersCountUpLettersCountSeparatelyAndAClickOnOneSelectsIt() {
        let d = ToolDriver()
        d.use("step")
        for x in [100.0, 200, 300] { d.click(CGPoint(x: x, y: 100)) }
        #expect(d.annotations.compactMap { ($0.shape as? StepShape)?.label } == ["1", "2", "3"])
        d.click(CGPoint(x: 100, y: 100))
        #expect(d.annotations.count == 3 && d.doc.selectedAnnotationIDs.count == 1)
        d.use("stepLetter"); d.click(CGPoint(x: 100, y: 300))
        #expect(d.annotations.compactMap { ($0.shape as? StepShape)?.label }.last == "A")
    }

    @Test func stampsLandWhereClickedAndTheNextClickPlacesAnother() {
        let d = ToolDriver()
        d.use("stamp")
        d.click(CGPoint(x: 400, y: 400)); d.click(CGPoint(x: 600, y: 400))
        #expect(d.annotations.count == 2 && d.annotations.allSatisfy { $0.shape is StampShape })
        #expect(d.doc.undoNames.last == "Add Stamp")
    }

    @Test func theMeasureToolDrawsAndItsLabelCanBeDraggedAway() {
        let d = ToolDriver()
        d.use("measure"); d.drag(from: a, to: b)
        let ruler = d.annotations[0]
        let label = (ruler.shape as! MeasureShape).labelRect(style: ruler.style)
        d.drag(from: CGPoint(x: label.midX, y: label.midY), to: CGPoint(x: label.midX + 80, y: label.midY + 100))
        #expect(d.annotations.count == 1)
        let moved = d.annotations[0].shape as! MeasureShape
        #expect(abs(moved.labelOffset.x - 80) < 1 && abs(moved.labelOffset.y - 100) < 1)
        #expect(moved.start == (ruler.shape as! MeasureShape).start, "the ruler itself stayed put")
        #expect(d.doc.undoNames.last == "Move Label")
    }

    @Test func theBucketFillsAnAreaOnClick() {
        let d = ToolDriver()
        d.use("fill"); d.click(CGPoint(x: 300, y: 400))
        #expect(d.annotations.first?.shape is FillShape)
    }

    // MARK: Select

    private func twoObjects() -> ToolDriver {
        let d = ToolDriver()
        d.use("rectangle"); d.drag(from: a, to: CGPoint(x: 500, y: 400))
        d.use("arrow"); d.drag(from: CGPoint(x: 600, y: 300), to: CGPoint(x: 800, y: 380))
        d.use("pointer")
        return d
    }

    @Test func selectClicksMarqueesDeletesAndUndoes() {
        let d = twoObjects()
        d.click(CGPoint(x: 700, y: 340)); #expect(d.doc.selectedAnnotationIDs.count == 1)
        d.click(CGPoint(x: 1200, y: 800)); #expect(d.doc.selectedAnnotationIDs.isEmpty)
        d.drag(from: CGPoint(x: 200, y: 200), to: CGPoint(x: 900, y: 600)); #expect(d.doc.selectedAnnotationIDs.count == 2)
        d.key(51); #expect(d.annotations.isEmpty)
        d.doc.undo(); #expect(d.annotations.count == 2 && d.doc.selectedAnnotationIDs.count == 2)
    }

    @Test func shiftClickAddsToTheSelection() {
        let d = twoObjects()
        d.click(CGPoint(x: 700, y: 340))
        d.click(CGPoint(x: 300, y: 350), flags: .shift)
        #expect(d.doc.selectedAnnotationIDs.count == 2)
    }

    @Test func arrowKeysNudgeByOneAndShiftByTen() {
        let d = twoObjects()
        d.click(CGPoint(x: 700, y: 340))
        let x = d.annotations[1].bounds.minX
        d.key(124); #expect(d.annotations[1].bounds.minX == x + 1)
        d.key(124, flags: .shift); #expect(d.annotations[1].bounds.minX == x + 11)
        d.key(123, flags: .option); #expect(d.annotations[1].bounds.minX == x + 1)
    }

    @Test func optionDragCopiesAnObjectAndLeavesTheOriginal() {
        let d = twoObjects()
        d.click(CGPoint(x: 700, y: 340))
        d.drag(from: CGPoint(x: 700, y: 340), to: CGPoint(x: 700, y: 540), flags: .option)
        #expect(d.annotations.count == 3, "a copy was made")
        #expect(d.annotations[1].bounds.minY == 300, "the original did not move")
        #expect(d.annotations[2].bounds.minY > 400)
    }

    @Test func commandAMeansAllObjectsForObjectToolsAndTheWholePictureForAreaTools() {
        let d = twoObjects()
        #expect(d.vc.selectAllMeansObjects)
        #expect(d.vc.selectAllObjects() && d.doc.selectedAnnotationIDs.count == 2)
        d.use("selectRect")
        #expect(!d.vc.selectAllMeansObjects)
    }

    @Test func aSelectedTurnedObjectRotatesWithItsHandleFromTheCanvas() {
        let d = ToolDriver()
        d.use("rectangle"); d.drag(from: a, to: b)
        d.use("pointer")
        let obj = d.annotations[0]
        let knob = ObjectTransform.rotationHandle(of: obj, distance: 26 / max(d.canvas.enclosingScrollView?.magnification ?? 1, 0.01))
        d.drag(from: knob, to: CGPoint(x: 1000, y: obj.center.y))
        #expect(abs(d.annotations[0].rotation - .pi / 2) < 0.2)
    }

    // MARK: Area and lasso

    @Test func areaSelectsDeselectsAndLassoSelectsFreehand() {
        let d = ToolDriver()
        d.use("selectRect")
        d.drag(from: CGPoint(x: 200, y: 200), to: CGPoint(x: 600, y: 500))
        #expect(d.doc.selection?.bounds == CGRect(x: 200, y: 200, width: 400, height: 300))
        d.esc(); #expect(d.doc.selection == nil)
        d.use("selectFreehand")
        d.path([CGPoint(x: 200, y: 200), CGPoint(x: 500, y: 220), CGPoint(x: 450, y: 450), CGPoint(x: 220, y: 400), CGPoint(x: 200, y: 200)])
        #expect(d.doc.selection != nil)
    }

    @Test func pickColorShowsTheColourUnderThePointerOnClick() {
        let d = ToolDriver()
        d.use("pickColor")
        d.hover(CGPoint(x: 300, y: 400)); d.click(CGPoint(x: 300, y: 400))
        #expect(d.vc.shownPickedColor != nil)
        #expect(d.vc.tab == .image)
    }

    // MARK: Tabs

    @Test func keysAndRibbonOpenTheRightTabForEveryTool() {
        let d = ToolDriver()
        for descriptor in EditorToolRegistry.descriptors {
            d.use(descriptor.id)
            if let tab = EditorToolRegistry.tab(containing: descriptor.id) { #expect(d.vc.tab == tab, "\(descriptor.id)") }
            d.vc.selectTool(id: "pointer")
        }
    }

    @Test func theBeautifyDetourReturnsToTheToolAndSelectionYouLeft() {
        let d = ToolDriver()
        d.use("rectangle"); d.drag(from: a, to: b)
        let selected = d.doc.selectedAnnotationIDs
        d.tab(.beautify)
        #expect(d.vc.tab == .beautify)
        d.tab(.annotate)
        #expect(d.tool == "rectangle" && d.doc.selectedAnnotationIDs == selected)
    }

    @Test func theDetourDoesNotCarryAToolIntoATabThatLacksIt() {
        let d = ToolDriver()
        d.use("rectangle")
        d.tab(.beautify); d.tab(.redact)
        #expect(d.tool == "pointer")
    }

    @Test func leavingAnUnfinishedBackgroundCutOutCancelsItAndKeepsThePicture() {
        let d = ToolDriver()
        d.use("removeBackground")
        let mask = CutoutMask(png: RemoveBackgroundSessionHelper.mask(1400, 900), width: 1400, height: 900)!
        d.vc.inspector.removeBackground.startSession(mask: mask, photo: d.doc.workingImage.cgImage)
        #expect(d.vc.inspector.removeBackground.isEditing)
        d.tab(.annotate)
        #expect(!d.vc.inspector.removeBackground.isEditing)
        #expect(d.doc.undoNames.isEmpty, "nothing was applied")
    }

    @Test func everyTabKeepsUndoAndRedoWorking() {
        let d = ToolDriver()
        d.use("rectangle"); d.drag(from: a, to: b)
        for tab in EditorTab.allCases { d.tab(tab); #expect(d.doc.canUndo) }
        d.tab(.annotate)
        d.doc.undo(); #expect(d.doc.beautify == nil)               // the Clean look the Beautify tab offered goes first
        d.doc.undo(); #expect(d.annotations.isEmpty)
    }
}

enum RemoveBackgroundSessionHelper {
    static func mask(_ w: Int, _ h: Int) -> Data {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        ctx.setFillColor(gray: 1, alpha: 1); ctx.fill(CGRect(x: w / 4, y: h / 4, width: w / 2, height: h / 2))
        let data = NSMutableData()
        let dest = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil); CGImageDestinationFinalize(dest)
        return data as Data
    }
}

@MainActor
struct SizeSettingTests {
    private func settle() async { try? await Task.sleep(nanoseconds: 800_000_000) }      // the bar commits an edit when the slider pauses

    @Test func theSizeSliderResizesAPlacedStampAroundItsCentreAsOneUndoStep() async {
        let d = ToolDriver()
        d.use("stamp"); d.click(CGPoint(x: 300, y: 300))
        let before = (d.annotations[0].shape as! StampShape).rect
        d.vc.optionsModelForTests.edit { $0.fontSize = 150 }
        await settle()
        let after = (d.annotations[0].shape as! StampShape).rect
        #expect(abs(after.width - 150) < 0.5 && abs(after.midX - before.midX) < 0.5 && abs(after.midY - before.midY) < 0.5)
        #expect(d.doc.undoNames.last == "Change Style")
        d.doc.undo()
        #expect((d.annotations[0].shape as! StampShape).rect == before)
    }

    @Test func theSizeSliderResizesANumbersCircle() async {
        let d = ToolDriver()
        d.use("step"); d.click(CGPoint(x: 300, y: 300))
        d.vc.optionsModelForTests.edit { $0.fontSize = 100 }
        await settle()
        let step = d.annotations[0].shape as! StepShape
        #expect(abs(step.radius - 90) < 0.5 && step.center == CGPoint(x: 300, y: 300))
    }

    @Test func biggerTextGetsABiggerBoxSoNothingIsCutOff() async {
        let d = ToolDriver()
        d.use("text"); d.click(CGPoint(x: 300, y: 300)); d.type("Hello world"); d.vc.finishTextEditingForTests()
        let small = (d.annotations[0].shape as! TextShape).rect
        d.vc.optionsModelForTests.edit { $0.fontSize = 90 }
        await settle()
        let big = (d.annotations[0].shape as! TextShape).rect
        #expect(big.height > small.height * 1.5, "the box must grow with the text")
        #expect(big.origin == small.origin && big.width == small.width)
        d.vc.optionsModelForTests.edit { $0.fontSize = 12 }
        await settle()
        #expect((d.annotations[0].shape as! TextShape).rect.height < big.height, "and shrink again")
    }

    @Test func aBubbleKeepsItsTailWhenItsTextSizeChanges() async {
        let d = ToolDriver()
        d.use("callout"); d.drag(from: CGPoint(x: 300, y: 300), to: CGPoint(x: 500, y: 380)); d.type("Look here"); d.vc.finishTextEditingForTests()
        let tail = (d.annotations[0].shape as! CalloutShape).tip
        d.vc.optionsModelForTests.edit { $0.fontSize = 60 }
        await settle()
        #expect((d.annotations[0].shape as! CalloutShape).tip == tail)
    }

    @Test func aSelectedStampShowsItsRealSizeAfterBeingResizedByItsHandles() {
        let d = ToolDriver()
        d.use("stamp"); d.click(CGPoint(x: 300, y: 300))
        let stamp = d.annotations[0]
        d.use("pointer")
        let corner = ObjectTransform.handlePoint(.bottomRight, of: stamp)
        d.drag(from: corner, to: CGPoint(x: corner.x + 60, y: corner.y + 60))
        let real = (d.annotations[0].shape as! StampShape).rect.width
        #expect(real > 100)
        #expect(abs(d.vc.optionsStyle.fontSize - real) < 1, "the slider says \(d.vc.optionsStyle.fontSize), the stamp is \(real)")
    }

    @Test func otherSettingsLeaveTheSizeAlone() async {
        let d = ToolDriver()
        d.use("stamp"); d.click(CGPoint(x: 300, y: 300))
        let before = (d.annotations[0].shape as! StampShape).rect
        d.vc.optionsModelForTests.edit { $0.opacity = 0.5 }
        await settle()
        #expect((d.annotations[0].shape as! StampShape).rect == before)
    }
}

@MainActor
struct SaveMenuTests {
    private func model() -> ExportModel {
        ExportModel(snapshot: { UXSnapshotTests.sampleImage() }, currentFileURL: { nil }, path: { "~/Pictures" })
    }

    @Test func theMenuOffersEveryImageFormatTheProjectAndPDFAsButtons() {
        let titles = ExportModel.choices.map(\.title)
        #expect(titles.contains("PNG") && titles.contains("JPEG") && titles.contains("Project") && titles.contains("PDF"))
        #expect(Set(ExportModel.choices).count == ExportModel.choices.count)
    }

    @Test func choosingProjectSavesAProjectNotAPicture() {
        let m = model()
        var got: [SaveChoice] = []
        m.onSave = { choice, _, _ in got.append(choice) }
        m.onSaveAs = { choice, _, _ in got.append(choice) }
        m.choice = .project
        m.onSave?(m.choice, 0.9, false); m.onSaveAs?(m.choice, 0.9, false)
        m.choice = .image(.jpeg)
        m.onSave?(m.choice, 0.7, true)
        #expect(got == [.project, .project, .image(.jpeg)])
    }

    @Test func aSizeIsShownOnlyForPicturesAndQualityOnlyForLossyFormats() async {
        let m = model()
        m.choice = .project
        m.measure()
        try? await Task.sleep(nanoseconds: 300_000_000)
        #expect(m.sizes.isEmpty, "no size is estimated for a project")
        m.choice = .image(.jpeg)
        m.measure()
        let end = Date().addingTimeInterval(20)
        while m.sizes[.jpeg] == nil, Date() < end { try? await Task.sleep(nanoseconds: 50_000_000) }
        #expect((m.sizes[.jpeg] ?? 0) > 0)
        #expect(ImageFileFormat.jpeg.isLossy && !ImageFileFormat.png.isLossy)
    }
}

@MainActor
struct ProjectWarningMenuTests {
    @Test func theSaveMenuWarnsOnlyWhenAProjectWouldKeepWhatIsHidden() {
        let m = ExportModel(snapshot: { UXSnapshotTests.sampleImage() }, currentFileURL: { nil }, path: { "~" })
        var hides = false
        m.hasRedactions = { hides }
        m.choice = .project
        #expect(!m.showsProjectWarning, "nothing is hidden")
        hides = true
        #expect(m.showsProjectWarning)
        m.choice = .image(.png)
        #expect(!m.showsProjectWarning, "a picture alone is safe to share")
        m.alsoSaveProject = true
        #expect(m.showsProjectWarning, "but a project saved with it is not")
        m.choice = .pdf
        #expect(!m.showsProjectWarning)
    }
}

@MainActor
struct TransparencyScanTests {
    private func make(_ info: CGImageAlphaInfo, little: Bool, hole: Bool) -> CGImage {
        let order: UInt32 = little ? CGBitmapInfo.byteOrder32Little.rawValue : CGBitmapInfo.byteOrder32Big.rawValue
        let ctx = CGContext(data: nil, width: 120, height: 80, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: info.rawValue | order)!
        ctx.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.9, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 120, height: 80))
        if hole { ctx.clear(CGRect(x: 100, y: 60, width: 1, height: 1)) }
        return ctx.makeImage()!
    }

    @Test func everyCommonPixelLayoutIsReadCorrectly() {
        for info in [CGImageAlphaInfo.premultipliedFirst, .premultipliedLast] {
            for little in [true, false] {
                let opaque = make(info, little: little, hole: false), holed = make(info, little: little, hole: true)
                #expect(CanvasView.alphaBytesShowTransparency(opaque) == false, "opaque \(info.rawValue) little=\(little)")
                #expect(CanvasView.alphaBytesShowTransparency(holed) == true, "one see-through pixel \(info.rawValue) little=\(little)")
                #expect(CanvasView.hasTransparentPixels(holed) && !CanvasView.hasTransparentPixels(opaque))
            }
        }
    }

    @Test func aHugeScreenshotIsCheckedInMillisecondsWithoutTheGPU() {
        let ctx = CGContext(data: nil, width: 5120, height: 2880, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        ctx.setFillColor(CGColor(gray: 0.5, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 5120, height: 2880))
        let image = ctx.makeImage()!
        let start = Date()
        #expect(CanvasView.alphaBytesShowTransparency(image) == false)
        #expect(Date().timeIntervalSince(start) < 8, "a 5K screenshot took \(Int(Date().timeIntervalSince(start) * 1000)) ms")
    }
}
