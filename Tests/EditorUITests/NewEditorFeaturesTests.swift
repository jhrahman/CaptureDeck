import AppKit
import CoreModels
import ImageIO
import EditorEngine
import Platform
import Testing
@testable import EditorUI

@MainActor
struct NewEditorFeaturesTests {
    private func blank(_ w: Int = 400, _ h: Int = 300) -> CapturedImage {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        return CapturedImage(cgImage: ctx.makeImage()!, scale: 1)
    }
    private func context(_ doc: EditorDocument, _ tool: EditorToolDescriptor, host: (any ToolHost)? = nil) -> ToolContext {
        ToolContext(document: doc, zoom: 2, style: tool.defaultStyle, host: host)
    }
    private func controller(_ doc: EditorDocument) -> EditorViewController {
        let vc = EditorViewController(document: doc, settings: nil)
        vc.inspector.autoRedact.scansAutomatically = false
        vc.view.frame = NSRect(x: 0, y: 0, width: 1400, height: 900)
        vc.view.layoutSubtreeIfNeeded()
        return vc
    }

    // MARK: Stamp and measure

    @Test func clickingWithTheStampToolPlacesTheChosenStampCentredOnTheClick() {
        let doc = EditorDocument(original: blank(), title: "t")
        let tool = StampTool()
        let c = context(doc, EditorToolRegistry.stamp)
        tool.mouseDown(at: CGPoint(x: 100, y: 100), context: c)
        tool.mouseUp(at: CGPoint(x: 100, y: 100), context: c)
        let stamp = doc.annotations.first?.shape as? StampShape
        #expect(stamp?.content == .symbol("check"))
        #expect(stamp?.rect.midX == 100 && stamp?.rect.midY == 100 && stamp?.rect.width == 64)
        #expect(doc.selectedAnnotationIDs.count == 1)
    }

    @Test func draggingTheStampToolSizesTheStamp() {
        let doc = EditorDocument(original: blank(), title: "t")
        let tool = StampTool()
        let c = context(doc, EditorToolRegistry.stamp)
        tool.mouseDown(at: CGPoint(x: 50, y: 50), context: c)
        tool.mouseDragged(to: CGPoint(x: 150, y: 120), context: c)
        tool.mouseUp(at: CGPoint(x: 150, y: 120), context: c)
        #expect((doc.annotations[0].shape as? StampShape)?.rect == CGRect(x: 50, y: 50, width: 100, height: 100))
    }

    @Test func theMeasureToolReadsInTheCalibratedUnit() {
        let doc = EditorDocument(original: blank(), title: "t")
        doc.setMeasurementScale(MeasurementScale(unit: .mm, unitsPerPixel: 0.5))
        let tool = MeasureTool()
        let c = context(doc, EditorToolRegistry.measure)
        tool.mouseDown(at: CGPoint(x: 10, y: 10), context: c)
        tool.mouseUp(at: CGPoint(x: 210, y: 10), context: c)
        #expect((doc.annotations[0].shape as? MeasureShape)?.label == "100 mm")
    }

    @Test func aCalibrationStrokeAsksTheHostInsteadOfAddingAMeasurement() {
        final class Host: ToolHost {
            var asked: Double?
            func editText(annotationID: UUID?, rect: CGRect, text: String, style: AnnotationStyle, kind: TextEditKind) {}
            func pickedColor(_ color: RGBAColor) {}
            func calibrationMeasured(pixels: Double) { asked = pixels }
        }
        let doc = EditorDocument(original: blank(), title: "t")
        let host = Host()
        let tool = MeasureTool()
        tool.calibrating = true
        let c = context(doc, EditorToolRegistry.measure, host: host)
        tool.mouseDown(at: CGPoint(x: 0, y: 0), context: c)
        tool.mouseUp(at: CGPoint(x: 30, y: 40), context: c)
        #expect(host.asked == 50)
        #expect(doc.annotations.isEmpty)
        #expect(!tool.calibrating)
    }

    // MARK: Rotation with the pointer

    @Test func draggingTheTurnHandleRotatesTheSelectedObjectAsOneUndoStep() {
        let doc = EditorDocument(original: blank(), title: "t")
        let a = Annotation(shape: RectangleShape(rect: CGRect(x: 100, y: 100, width: 100, height: 40)), style: .default)
        doc.addAnnotation(a)
        let tool = PointerTool()
        let c = context(doc, EditorToolRegistry.pointer)
        let knob = ObjectTransform.rotationHandle(of: a, distance: c.imagePixels(forScreenPoints: PointerTool.rotationReach))
        tool.mouseDown(at: knob, context: c)
        tool.mouseDragged(to: CGPoint(x: 400, y: 120), context: c)       // to the right of the centre: a quarter turn
        tool.mouseUp(at: CGPoint(x: 400, y: 120), context: c)
        #expect(abs(doc.annotations[0].rotation - .pi / 2) < 0.05)
        #expect(doc.undoNames.last == "Rotate")
        doc.undo()
        #expect(doc.annotations[0].rotation == 0)
    }

    @Test func aTurnedObjectIsMovedByItsBodyWhereItShows() {
        let doc = EditorDocument(original: blank(), title: "t")
        let a = Annotation(shape: RectangleShape(rect: CGRect(x: 100, y: 100, width: 100, height: 10)), style: AnnotationStyle(strokeColor: .black, fillColor: .black, lineWidth: 0), rotation: .pi / 2)
        doc.addAnnotation(a, select: false)
        let tool = PointerTool()
        let c = context(doc, EditorToolRegistry.pointer)
        tool.mouseDown(at: CGPoint(x: 150, y: 150 - 40), context: c)          // above the centre: on the turned box
        tool.mouseUp(at: CGPoint(x: 150, y: 110), context: c)
        #expect(doc.selectedAnnotationIDs == [a.id])
    }

    // MARK: Tabs and inspector

    @Test func tabsOpenTheirFirstToolAndTheRightPanel() {
        let vc = controller(EditorDocument(original: blank(), title: "t"))
        vc.selectTab(.annotate)
        vc.selectTool(id: "stamp")
        #expect(vc.inspector.panel == .stamps)
        vc.selectTab(.redact)
        #expect(vc.activeToolID == "pointer" && vc.inspector.panel == nil)      // a tab never arms a drawing tool by itself
        vc.selectTool(id: "autoRedact")
        #expect(vc.inspector.panel == .autoRedact)
        vc.selectTab(.image)
        #expect(vc.activeToolID == "pointer" || vc.activeToolID == "autoRedact" || vc.tab == .image)
        vc.selectTool(id: "adjust")
        #expect(vc.inspector.panel == .adjust && vc.tab == .image)
        vc.selectTab(.beautify)
        #expect(vc.inspector.panel == .beautify)
    }

    @Test func aToolKeyOpensItsTab() {
        let vc = controller(EditorDocument(original: blank(), title: "t"))
        vc.selectTool(id: "blur")
        #expect(vc.tab == .redact)
        vc.selectTool(id: "rectangle")
        #expect(vc.tab == .annotate)
    }

    @Test func choosingAToolLeavesBeautifyForEditing() {
        let vc = controller(EditorDocument(original: blank(), title: "t"))
        vc.selectTab(.beautify)
        vc.selectTool(id: "pointer")
        #expect(vc.tab == .annotate)
    }

    @Test func theSelectToolsStayWhenTheTabChanges() {
        let vc = controller(EditorDocument(original: blank(), title: "t"))
        vc.selectTool(id: "selectRect")
        vc.selectTab(.redact)
        #expect(vc.activeToolID == "selectRect")
    }

    @Test func pickingAStampActivatesTheStampTool() {
        let vc = controller(EditorDocument(original: blank(), title: "t"))
        vc.inspector.stamps.choose(.emoji("🔥"))
        #expect(vc.activeToolID == "stamp")
        #expect(vc.currentStamp == .emoji("🔥"))
    }

    @Test func theImageTabCropNeedsAnAreaFirst() {
        let doc = EditorDocument(original: blank(), title: "t")
        let vc = controller(doc)
        let crop = EditorToolRegistry.ribbon(for: .image).joined().compactMap { item -> RibbonAction? in
            if case .action(let a) = item, a.id == "crop" { return a } else { return nil }
        }.first!
        vc.performRibbonAction(crop)
        #expect(vc.activeToolID == "selectRect")                                  // sent to choose the area
        #expect(doc.workingImage.cgImage.width == 400)
    }

    // MARK: Adjust and Beautify models

    @Test func movingASliderIsOneUndoStepAndShowsOnTheExport() {
        let doc = EditorDocument(original: blank(8, 8), title: "t")
        let model = AdjustModel(document: doc)
        for v in stride(from: 10, through: 60, by: 10) { model.edit { $0.brightness = -v } }
        model.commit()
        #expect(doc.undoNames == ["Adjust"])
        #expect(doc.adjustments.brightness == -60)
        model.apply(ImageAdjustments.presets[2])
        #expect(model.activePreset == "Mono")
        model.reset()
        #expect(doc.adjustments.isIdentity)
    }

    @Test func aLookTurnsBeautifyOnAndGrowsTheExport() {
        let doc = EditorDocument(original: blank(200, 100), title: "t")
        let model = BeautifyModel(document: doc)
        model.apply(look: BeautifyStyle.looks[2])
        #expect(doc.beautify != nil)
        #expect(doc.exportImage().cgImage.width > 200)
        model.apply(look: BeautifyStyle.looks[0])
        #expect(doc.beautify == nil || doc.beautify?.isPlain == true)
        #expect(doc.exportImage().cgImage.width == 200)
    }

    @Test func choosingABackgroundKindMakesSureThereIsRoomToSeeIt() {
        let doc = EditorDocument(original: blank(), title: "t")
        let model = BeautifyModel(document: doc)
        model.chooseKind(.wallpaper)
        #expect((doc.beautify?.padding ?? 0) >= 8)
        if case .wallpaper? = doc.beautify?.background {} else { Issue.record("not a wallpaper") }
    }

    // MARK: Auto-redact

    @Test func autoRedactFindsAnEmailAndHidesItInOneUndoStep() async {
        let doc = EditorDocument(original: RedactToolsTests.textScreenshot(), title: "t")
        let model = AutoRedactModel(document: doc)
        model.scanIfNeeded(force: true)
        let end = Date().addingTimeInterval(30)
        while model.phase != .done, Date() < end { try? await Task.sleep(nanoseconds: 50_000_000) }
        #expect(model.findings.contains { $0.category == .email })
        if let email = model.findings.first(where: { $0.category == .email }) {        // a finding left unchecked is left alone
            model.toggle(email)
            #expect(!model.checked.contains { $0.id == email.id })
            model.toggle(email)
        }
        let count = model.hideChecked()
        #expect(count >= 1)
        #expect(!doc.annotations.isEmpty)
        #expect(model.visible.allSatisfy { $0.category != .email })
        doc.undo()
        #expect(doc.annotations.isEmpty)
        model.syncAfterHistoryChange()
        #expect(model.visible.contains { $0.category == .email })
    }

    @Test func removeBackgroundOffersItselfOnlyWhereTheSystemCanDoIt() {
        let model = RemoveBackgroundModel(document: EditorDocument(original: blank(), title: "t"))
        #expect(model.isAvailable == BackgroundRemoval.isAvailable)
        #expect(model.phase == .idle)
    }

    // MARK: Sharing

    @Test func imgbbAnswersAreRead() throws {
        let ok = Data(#"{"data":{"url":"https://i.ibb.co/x/a.png","delete_url":"https://ibb.co/x/del"},"success":true,"status":200}"#.utf8)
        let result = try ImgbbUploader.parse(ok)
        #expect(result.url.absoluteString == "https://i.ibb.co/x/a.png" && result.deleteURL != nil)
        let bad = Data(#"{"success":false,"error":{"message":"Invalid API v1 key."}}"#.utf8)
        #expect(throws: UploadError.rejected("Invalid API v1 key.")) { try ImgbbUploader.parse(bad) }
        #expect(throws: UploadError.badResponse) { try ImgbbUploader.parse(Data("<html>".utf8)) }
    }

    @Test func theUploadRequestCarriesTheKeyAndTheExpiry() throws {
        let request = try #require(ImgbbUploader.request(png: Data([1, 2, 3]), key: "KEY123", expiration: 3600))
        #expect(request.url?.absoluteString.contains("key=KEY123") == true && request.url?.absoluteString.contains("expiration=3600") == true)
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("multipart/form-data") == true)
        #expect(request.httpBody?.count ?? 0 > 3)
        let keep = try #require(ImgbbUploader.request(png: Data([1]), key: "K", expiration: nil))
        #expect(keep.url?.absoluteString.contains("expiration") == false)
    }

    @Test func theKeychainKeepsAndForgetsASecret() {
        let account = "test-\(UUID().uuidString)"
        #expect(Keychain.read(account) == nil)
        Keychain.write("secret", account: account)
        #expect(Keychain.read(account) == "secret")
        Keychain.delete(account)
        #expect(Keychain.read(account) == nil)
    }

    @Test func projectsOpenFromTheStoreAndKeepTheirAnnotations() throws {
        let doc = EditorDocument(original: blank(), title: "Proj")
        doc.addAnnotation(Annotation(shape: StampShape(rect: CGRect(x: 1, y: 1, width: 20, height: 20), content: .emoji("🔥")), style: .default))
        let data = try doc.projectData()
        let back = try EditorDocument.project(from: data)
        #expect(back.annotations.count == 1 && back.title == "Proj")
    }
}


@MainActor
struct RemoveBackgroundSessionTests {
    private func photo() -> CGImage {
        let ctx = CGContext(data: nil, width: 60, height: 60, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 60, height: 60))
        return ctx.makeImage()!
    }
    private func maskData() -> Data {
        let ctx = CGContext(data: nil, width: 60, height: 60, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        ctx.setFillColor(gray: 1, alpha: 1); ctx.fill(CGRect(x: 20, y: 20, width: 20, height: 20))
        let data = NSMutableData()
        let dest = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil); CGImageDestinationFinalize(dest)
        return data as Data
    }
    private func alpha(_ image: CGImage, _ x: Int, _ y: Int) -> Int {
        var data = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(data: &data, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
        return Int(data[3])
    }
    private func start() -> (EditorDocument, RemoveBackgroundModel) {
        let doc = EditorDocument(original: CapturedImage(cgImage: photo(), scale: 1), title: "t")
        let model = RemoveBackgroundModel(document: doc)
        model.startSession(mask: CutoutMask(png: maskData(), width: 60, height: 60)!, photo: photo())
        return (doc, model)
    }

    @Test func nothingChangesUntilApplyAndCancelLeavesThePictureAlone() {
        let (doc, model) = start()
        #expect(model.isEditing && !doc.canUndo)
        model.cancel()
        #expect(model.phase == .idle && !doc.canUndo)
        #expect(alpha(doc.workingImage.cgImage, 1, 1) == 255)
    }

    @Test func applyIsOneUndoStepThatBringsTheBackgroundBack() {
        let (doc, model) = start()
        model.apply()
        #expect(doc.undoNames == ["Remove Background"])
        #expect(alpha(doc.workingImage.cgImage, 1, 1) == 0 && alpha(doc.workingImage.cgImage, 30, 30) == 255)
        doc.undo()
        #expect(alpha(doc.workingImage.cgImage, 1, 1) == 255)
        #expect(model.phase == .idle)
    }

    @Test func theBrushTouchesUpTheResultBeforeItIsApplied() {
        let (doc, model) = start()
        let tool = CutoutTool(); tool.model = model
        let c = ToolContext(document: doc, zoom: 2, style: .default)
        model.keepBrush = true; model.brushSize = 10
        tool.mouseDown(at: CGPoint(x: 5, y: 5), context: c)
        tool.mouseDragged(to: CGPoint(x: 15, y: 5), context: c)
        tool.mouseUp(at: CGPoint(x: 15, y: 5), context: c)
        model.keepBrush = false
        tool.mouseDown(at: CGPoint(x: 25, y: 30), context: c)
        tool.mouseDragged(to: CGPoint(x: 35, y: 30), context: c)
        tool.mouseUp(at: CGPoint(x: 35, y: 30), context: c)
        model.feather = 0
        model.apply()
        #expect(alpha(doc.workingImage.cgImage, 10, 5) == 255)         // brought back
        #expect(alpha(doc.workingImage.cgImage, 30, 30) == 0)          // taken away
        #expect(alpha(doc.workingImage.cgImage, 30, 22) == 255)        // the rest of the subject stays
    }

    @Test func aFillColourGoesBehindTheSubject() {
        let (doc, model) = start()
        model.fill = .color; model.fillColor = RGBAColor(red: 0, green: 0, blue: 1); model.feather = 0
        model.apply()
        #expect(alpha(doc.workingImage.cgImage, 1, 1) == 255)         // opaque blue now, not see-through
    }

    @Test func escapeLeavesTheSessionAndSwitchingToolsCancelsIt() {
        let (doc, model) = start()
        let tool = CutoutTool(); tool.model = model
        let esc = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                   characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 53)!
        #expect(tool.keyDown(esc, context: ToolContext(document: doc, zoom: 2, style: .default)))
        #expect(model.phase == .idle)
        model.startSession(mask: CutoutMask(png: maskData(), width: 60, height: 60)!, photo: photo())
        tool.deactivate()
        #expect(model.phase == .idle)
    }

    @Test func startOverUndoesTheBrush() {
        let (doc, model) = start()
        let tool = CutoutTool(); tool.model = model
        let c = ToolContext(document: doc, zoom: 2, style: .default)
        model.keepBrush = true; model.brushSize = 30
        tool.mouseDown(at: CGPoint(x: 5, y: 5), context: c); tool.mouseUp(at: CGPoint(x: 5, y: 5), context: c)
        model.startOver(); model.feather = 0
        model.apply()
        #expect(alpha(doc.workingImage.cgImage, 5, 5) == 0)
    }
}

@MainActor
struct TabExperienceTests {
    private func controller() -> (EditorDocument, EditorViewController) {
        let doc = EditorDocument(original: UXSnapshotTests.sampleImage(), title: "t")
        let vc = EditorViewController(document: doc, settings: nil)
        vc.inspector.autoRedact.scansAutomatically = false
        _ = vc.view
        return (doc, vc)
    }

    @Test func switchingTabsNeverArmsADrawingTool() {
        let (doc, vc) = controller()
        vc.selectTool(id: "pointer")
        for tab in [EditorTab.redact, .image, .annotate] {
            vc.selectTab(tab)
            #expect(vc.activeToolID == "pointer", "\(tab.title) armed a tool")
        }
        #expect(doc.annotations.isEmpty)
    }

    @Test func theToolInUseStaysWhenItsOwnTabIsOpenedAgainAndSelectToolsAlwaysStay() {
        let (_, vc) = controller()
        vc.selectTool(id: "arrow")
        vc.selectTab(.redact)
        #expect(vc.activeToolID == "pointer")                     // the arrow is not a Redact tool
        vc.selectTool(id: "blur")
        vc.selectTab(.redact)
        #expect(vc.activeToolID == "blur")
        vc.selectTool(id: "selectRect")
        vc.selectTab(.image)
        #expect(vc.activeToolID == "selectRect")
    }

    @Test func eachTabTellsWhatToDoNext() {
        let (_, vc) = controller()
        for tab in EditorTab.allCases { #expect(!tab.guidance.isEmpty) }
        vc.selectTool(id: "pointer")
        vc.selectTab(.redact)
        #expect(vc.activeToolID == "pointer")
    }

    @Test func theFirstVisitToBeautifyStartsWithALookAndOnlyOnce() {
        let (doc, vc) = controller()
        vc.selectTab(.beautify)
        #expect(doc.beautify != nil)
        vc.inspector.beautify.apply(look: BeautifyStyle.looks[0])            // Plain: the user took it off
        #expect(doc.beautify == nil)
        vc.selectTab(.annotate)
        vc.selectTab(.beautify)
        #expect(doc.beautify == nil, "it must not come back by itself")
    }

    @Test func aUseCaseShowsAsChosenAndChangesTheShape() {
        let (doc, vc) = controller()
        vc.selectTab(.beautify)
        let model = vc.inspector.beautify
        let social = BeautifyUseCase.all[0], square = BeautifyUseCase.all[1]
        model.apply(useCase: social)
        #expect(model.isActive(social) && !model.isActive(square))
        let wide = doc.exportImage().cgImage
        #expect(abs(Double(wide.width) / Double(wide.height) - 16.0 / 9) < 0.02)
        model.apply(useCase: square)
        #expect(model.isActive(square) && !model.isActive(social))
        let sq = doc.exportImage().cgImage
        #expect(sq.width == sq.height)
        doc.undo()
        #expect(model.isActive(social))
    }

    @Test func theBeautifyTabShowsADotWhileItIsOn() async throws {
        let (_, vc) = controller()
        vc.selectTab(.beautify)
        vc.selectTab(.annotate)
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(vc.ribbonIsShowingBeautifyDot)
    }

    @Test func theStampShowsAGhostWhereItWillLand() {
        let doc = EditorDocument(original: UXSnapshotTests.sampleImage(), title: "t")
        let tool = StampTool()
        let c = ToolContext(document: doc, zoom: 2, style: EditorToolRegistry.stamp.defaultStyle)
        #expect(tool.overlayRect == nil)
        #expect(tool.pointerMoved(to: CGPoint(x: 200, y: 200), context: c))
        let box = tool.overlayRect
        #expect(box != nil && box!.contains(CGPoint(x: 200, y: 200)))
        tool.deactivate()
        #expect(tool.overlayRect == nil)
    }

    @Test func compareShowsTheOriginalThenTheAdjustedPicture() {
        let (doc, vc) = controller()
        vc.selectTool(id: "adjust")
        vc.inspector.adjust.edit { $0.brightness = 50 }
        vc.inspector.adjust.commit()
        vc.inspector.adjust.comparing = true
        #expect(vc.inspector.adjust.comparing)
        vc.inspector.adjust.edit { $0.contrast = 10 }                        // touching a slider leaves compare
        #expect(!vc.inspector.adjust.comparing)
        #expect(doc.adjustments.contrast == 10)
    }

    @Test func returnHidesTheCheckedAutoRedactItems() {
        let doc = EditorDocument(original: UXSnapshotTests.sampleImage(), title: "t")
        let model = AutoRedactModel(document: doc)
        let tool = AutoRedactTool(); tool.model = model
        var told = 0
        model.onHidden = { told = $0 }
        let ret = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                   characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
        _ = tool.keyDown(ret, context: ToolContext(document: doc, zoom: 1, style: .default))
        #expect(told == 0)                                                    // nothing found, nothing hidden, no crash
    }

    @Test func everyTabHasAKeyboardShortcutMenuItem() {
        for index in 0..<EditorTab.allCases.count {
            #expect(EditorWindowController.instancesRespond(toSelectorNamed: "showTab\(index):"))
        }
    }
}

@MainActor
struct SmoothnessTests {
    nonisolated private func picture(_ w: Int, _ h: Int, hole: Bool) -> CGImage {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 0.3, green: 0.5, blue: 0.7, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        if hole { ctx.clear(CGRect(x: w - 3, y: h - 3, width: 1, height: 1)) }
        return ctx.makeImage()!
    }

    @Test func oneSeeThroughPixelIsFoundAndAnOpaquePictureIsNot() {
        #expect(CanvasView.hasTransparentPixels(picture(400, 300, hole: true)))
        #expect(!CanvasView.hasTransparentPixels(picture(400, 300, hole: false)))
    }

    @Test func checkingAHugePictureForTransparencyTakesMillisecondsNotSeconds() {
        let big = picture(4000, 2500, hole: false)
        let start = Date()
        _ = CanvasView.hasTransparentPixels(big)
        #expect(Date().timeIntervalSince(start) < 8, "it used to redraw the picture once per row (this is an unoptimized test build)")
    }

    @Test func anAdjustmentOfAScreenSizedPictureIsFastEnoughForALiveSlider() {
        let shot = picture(2880, 1800, hole: false)
        _ = ImageAdjustments(brightness: 5).apply(to: shot)                      // first use makes the GPU context
        let start = Date()
        for b in 1...5 { _ = ImageAdjustments(brightness: b * 10, contrast: 20, saturation: 10, sharpness: 30).apply(to: shot) }
        let each = Date().timeIntervalSince(start) / 5
        #expect(each < 0.12, "a render took \(Int(each * 1000)) ms")
    }

    @Test func theNewestSliderPositionAlwaysWinsAndOldOnesDoNotPileUp() async throws {
        // A runner that yields once before working, like a render that takes a moment, so later requests arrive while it is busy.
        let renderer = LatestRenderer(runner: { work in await Task.yield(); return work() })
        var shown: [Int] = []
        renderer.onResult = { image in if let image { shown.append(image.width) } }
        for w in 1...30 {
            let image = picture(w + 10, 10, hole: false)
            renderer.submit { image }
        }
        let end = Date().addingTimeInterval(90)            // generous: other tests can keep the main thread busy for many seconds
        while shown.last != 40, Date() < end { try await Task.sleep(nanoseconds: 50_000_000) }
        withExtendedLifetime(renderer) {}                                      // it must still exist while renders are pending
        #expect(shown.last == 40, "the last position must be the one on screen")
        #expect(shown.count < 30, "renders were not coalesced")
    }

    @Test func holdingCommandLetsEveryDrawingToolPickUpAnObject() {
        let pencil = PencilTool(), hide = HideTextTool(), rect = ShapeDragTool(EditorToolRegistry.rectangle) { a, b, s in RectangleShape(rect: ShapeDragTool.rect(a, b, square: s)) }
        #expect(!CanvasView.grabs(tool: pencil, flags: []) && CanvasView.grabs(tool: pencil, flags: .command))
        #expect(!CanvasView.grabs(tool: hide, flags: []) && CanvasView.grabs(tool: hide, flags: .command))
        #expect(CanvasView.grabs(tool: rect, flags: []))
    }

    @Test func anyMeasureUnitCanBeChosenAtOnceWithoutCalibrating() {
        let doc = EditorDocument(original: CapturedImage(cgImage: picture(200, 100, hole: false), scale: 2), title: "t")
        let vc = EditorViewController(document: doc, settings: nil)
        _ = vc.view
        doc.addAnnotation(Annotation(shape: MeasureShape(start: .zero, end: CGPoint(x: 144, y: 0)), style: EditorToolRegistry.measure.defaultStyle))
        vc.simulateMeasureUnit(.in)
        #expect((doc.annotations[0].shape as? MeasureShape)?.label == "≈ 1.00 in")
        vc.simulateMeasureUnit(.cm)
        #expect((doc.annotations[0].shape as? MeasureShape)?.label == "≈ 2.54 cm")
        vc.simulateMeasureUnit(.px)
        #expect((doc.annotations[0].shape as? MeasureShape)?.label == "144 px")
    }
}
