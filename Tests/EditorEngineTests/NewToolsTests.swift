import CoreGraphics
import CoreModels
import Foundation
import ImageIO
import Testing
@testable import EditorEngine

private let red = RGBAColor(red: 1, green: 0, blue: 0)

private func blank(_ w: Int = 40, _ h: Int = 30, color: RGBAColor = .white) -> CGImage {
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(color.cgColor); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    return ctx.makeImage()!
}

private func px(_ image: CGImage, _ x: Int, _ y: Int) -> [Int] {
    let w = image.width, h = image.height
    var data = [UInt8](repeating: 0, count: w * h * 4)
    let ctx = CGContext(data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    let i = (y * w + x) * 4
    return data[i..<i + 4].map(Int.init)
}

@MainActor struct RotationTests {
    private func rect(_ r: CGRect = CGRect(x: 10, y: 10, width: 20, height: 8)) -> Annotation {
        Annotation(shape: RectangleShape(rect: r), style: AnnotationStyle(strokeColor: red, fillColor: red, lineWidth: 0))
    }

    @Test func aTurnedObjectIsHitWhereItShowsNotWhereItWas() {
        let a = rect().rotated(to: .pi / 2)           // a wide box turned upright: now tall and narrow around (20, 14)
        #expect(a.hitTest(CGPoint(x: 20, y: 22), tolerance: 0))     // above/below the centre: inside the turned box
        #expect(!a.hitTest(CGPoint(x: 29, y: 14), tolerance: 0))    // the old right end is now empty
    }

    @Test func renderingTurnsTheShapeAroundItsCentre() throws {
        let a = rect(CGRect(x: 10, y: 14, width: 20, height: 4)).rotated(to: .pi / 2)
        let out = try #require(AnnotationRenderer.render([a], onto: blank()))
        #expect(px(out, 20, 8) == [255, 0, 0, 255])        // the turned box reaches up
        #expect(px(out, 12, 16) == [255, 255, 255, 255])   // and its old left end is gone
    }

    @Test func rotationSurvivesSaveAndLoad() throws {
        let a = rect().rotated(to: 0.5)
        let back = Annotation(record: try a.record())
        #expect(abs(back.rotation - 0.5) < 1e-9)
        #expect(back.id == a.id)
    }

    @Test func effectsAndLinesCannotBeTurned() {
        let line = Annotation(shape: LineShape(start: .zero, end: CGPoint(x: 10, y: 0)), style: .default, rotation: 1)
        let blur = Annotation(shape: BlurShape(rect: CGRect(x: 0, y: 0, width: 5, height: 5)), style: .default, rotation: 1)
        #expect(line.rotation == 0 && blur.rotation == 0)
    }

    @Test func aQuarterTurnOfThePictureTurnsTheObjectToo() {
        let turn = ImageOperation.rotate(quarterTurns: 1).annotationTransform(imageWidth: 40, imageHeight: 30)
        let moved = rect().applying(turn)
        #expect(abs(moved.rotation - .pi / 2) < 1e-9)
    }

    @Test func aFlipMirrorsTheTurn() {
        let flip = ImageOperation.flipHorizontal.annotationTransform(imageWidth: 40, imageHeight: 30)
        let moved = rect().rotated(to: 0.4).applying(flip)
        #expect(abs(moved.rotation + 0.4) < 1e-9)
    }

    @Test func undoOfATurnPutsTheOldAngleBack() {
        let doc = EditorDocument(original: CapturedImage(cgImage: blank(), scale: 1), title: "t")
        let a = rect()
        doc.addAnnotation(a)
        doc.updateAnnotations([a.rotated(to: 1)], name: "Rotate")
        #expect(doc.annotation(withID: a.id)?.rotation == 1)
        doc.undo()
        #expect(doc.annotation(withID: a.id)?.rotation == 0)
    }
}

@MainActor struct StampAndMeasureTests {
    @Test func everyBuiltInStampParsesIntoARealPath() {
        for symbol in StampLibrary.symbols {
            let box = StampLibrary.path(for: symbol).boundingBoxOfPath
            #expect(box.width > 3 && box.height > 3, "\(symbol.id)")
            #expect(box.minX >= 0 && box.maxX <= 24 && box.minY >= 0 && box.maxY <= 24, "\(symbol.id) stays in its 24 × 24 grid")
        }
    }

    @Test func svgArcsBecomeCircles() {
        let box = SVGPathParser.path("M12 4a8 8 0 100 16 8 8 0 000-16z").boundingBoxOfPath
        #expect(abs(box.width - 16) < 0.2 && abs(box.height - 16) < 0.2)
        #expect(abs(box.midX - 12) < 0.2 && abs(box.midY - 12) < 0.2)
    }

    @Test func aSymbolStampDrawsInsideItsBox() throws {
        let stamp = Annotation(shape: StampShape(rect: CGRect(x: 5, y: 5, width: 24, height: 24), content: .symbol("cross")),
                               style: AnnotationStyle(strokeColor: red, lineWidth: 4))
        let out = try #require(AnnotationRenderer.render([stamp], onto: blank(60, 40)))
        #expect(px(out, 17, 17) == [255, 0, 0, 255])          // the crossing of the two strokes
        #expect(px(out, 50, 30) == [255, 255, 255, 255])
    }

    @Test func anEmojiStampDrawsSomething() throws {
        let stamp = Annotation(shape: StampShape(rect: CGRect(x: 0, y: 0, width: 40, height: 40), content: .emoji("🔥")), style: .default)
        let out = try #require(AnnotationRenderer.render([stamp], onto: blank(40, 40)))
        var changed = 0
        for y in stride(from: 0, to: 40, by: 3) { for x in stride(from: 0, to: 40, by: 3) where px(out, x, y) != [255, 255, 255, 255] { changed += 1 } }
        #expect(changed > 10)
    }

    @Test func stampsSurviveSaveAndLoad() throws {
        let a = Annotation(shape: StampShape(rect: CGRect(x: 1, y: 2, width: 3, height: 4), content: .emoji("👍")), style: .default)
        let back = Annotation(record: try a.record())
        #expect((back.shape as? StampShape)?.content == .emoji("👍"))
    }

    @Test func pixelDistanceReadsInPixels() {
        let m = MeasureShape(start: CGPoint(x: 0, y: 0), end: CGPoint(x: 30, y: 40))
        #expect(m.pixelLength == 50)
        #expect(m.label == "50 px")
    }

    @Test func calibratingAgainstAKnownSizeSetsTheScale() throws {
        let scale = try #require(MeasurementScale.calibrated(pixels: 200, length: 50, unit: .mm))
        #expect(MeasureShape(start: .zero, end: CGPoint(x: 100, y: 0), scale: scale).label == "25.0 mm")
        #expect(MeasurementScale.calibrated(pixels: 0, length: 5, unit: .mm) == nil)
    }

    @Test func unitsConvertIntoEachOther() throws {
        let mm = try #require(MeasurementScale.calibrated(pixels: 100, length: 25.4, unit: .mm))
        #expect(abs(mm.converted(to: .in).unitsPerPixel - 0.01) < 1e-9)
        #expect(mm.converted(to: .px) == .pixels)
    }

    @Test func resizingThePictureKeepsTheRealDistance() {
        let scale = MeasurementScale(unit: .mm, unitsPerPixel: 0.5)
        let m = MeasureShape(start: .zero, end: CGPoint(x: 100, y: 0), scale: scale)
        let doubled = m.applying(CGAffineTransform(scaleX: 2, y: 2)) as! MeasureShape
        #expect(doubled.label == m.label)
    }

    @Test func settingTheScaleUpdatesEveryMeasurementAndUndoes() {
        let doc = EditorDocument(original: CapturedImage(cgImage: blank(100, 100), scale: 1), title: "t")
        doc.addAnnotation(Annotation(shape: MeasureShape(start: .zero, end: CGPoint(x: 100, y: 0)), style: .default))
        let scale = MeasurementScale(unit: .cm, unitsPerPixel: 0.1)
        #expect(doc.setMeasurementScale(scale))
        #expect((doc.annotations[0].shape as? MeasureShape)?.label == "10.0 cm")
        doc.undo()
        #expect((doc.annotations[0].shape as? MeasureShape)?.label == "100 px")
        #expect(doc.measurementScale == .pixels)
    }
}

@MainActor struct MeasureUnitScopeTests {
    @Test func changingTheUnitLeavesUnselectedMeasurementsAlone() {
        let doc = EditorDocument(original: CapturedImage(cgImage: blank(100, 100), scale: 1), title: "t")
        doc.addAnnotation(Annotation(shape: MeasureShape(start: .zero, end: CGPoint(x: 100, y: 0)), style: .default))
        doc.clearAnnotationSelection()
        doc.setMeasurementScale(MeasurementScale(unit: .cm, unitsPerPixel: 0.1))
        #expect((doc.annotations[0].shape as? MeasureShape)?.label == "100 px")
        doc.selectAnnotations([doc.annotations[0].id])
        doc.setMeasurementScale(MeasurementScale(unit: .mm, unitsPerPixel: 1))
        #expect((doc.annotations[0].shape as? MeasureShape)?.label == "100 mm")
    }
}

@MainActor struct AdjustAndBeautifyTests {
    @Test func noAdjustmentReturnsTheSamePicture() {
        let image = blank()
        #expect(ImageAdjustments.none.apply(to: image) === image)
    }

    @Test func brightnessAndInvertChangePixels() {
        let grey = blank(8, 8, color: RGBAColor(red: 0.5, green: 0.5, blue: 0.5))
        let bright = ImageAdjustments(brightness: 60).apply(to: grey)
        #expect(px(bright, 4, 4)[0] > 140)
        let inverted = ImageAdjustments(invert: true).apply(to: blank(8, 8, color: RGBAColor(red: 1, green: 0, blue: 0)))
        #expect(px(inverted, 4, 4) == [0, 255, 255, 255])
    }

    @Test func monoPresetRemovesColour() {
        let mono = ImageAdjustments.presets.first { $0.name == "Mono" }!.values.apply(to: blank(8, 8, color: RGBAColor(red: 1, green: 0, blue: 0)))
        let p = px(mono, 4, 4)
        #expect(abs(p[0] - p[1]) < 4 && abs(p[1] - p[2]) < 4)
    }

    @Test func presetsAreRecognisedFromTheirValues() {
        #expect(ImageAdjustments.presets[1].values.matchingPreset?.name == "Vivid")
        #expect(ImageAdjustments(brightness: 3).matchingPreset == nil)
    }

    @Test func adjustmentsAreUndoableAndShownInTheExport() {
        let doc = EditorDocument(original: CapturedImage(cgImage: blank(8, 8, color: RGBAColor(red: 1, green: 0, blue: 0)), scale: 1), title: "t")
        doc.setAdjustments(ImageAdjustments(invert: true))
        #expect(px(doc.exportImage().cgImage, 2, 2) == [0, 255, 255, 255])
        doc.undo()
        #expect(px(doc.exportImage().cgImage, 2, 2) == [255, 0, 0, 255])
    }

    @Test func aSliderDragIsOneUndoStep() {
        let doc = EditorDocument(original: CapturedImage(cgImage: blank(), scale: 1), title: "t")
        let start = doc.adjustments
        for b in stride(from: 5, through: 50, by: 5) { doc.previewAdjustments(ImageAdjustments(brightness: b)) }
        doc.commitAdjustments(from: start)
        #expect(doc.undoNames == ["Adjust"])
        doc.undo()
        #expect(doc.adjustments == .none)
    }

    @Test func beautifyAddsPaddingAndAWindowBar() throws {
        let style = BeautifyStyle(background: .solid(red), padding: 10, cornerRadius: 0, shadow: .off, frame: .mac)
        let out = try #require(BeautifyRenderer.render(blank(40, 30), scale: 1, style: style))
        #expect(out.width == 60 && out.height == 30 + 32 + 20)
        #expect(px(out, 2, 2) == [255, 0, 0, 255])                       // the background
        #expect(px(out, 30, 10 + 32 + 5) == [255, 255, 255, 255])        // the picture, under the bar
    }

    @Test func retinaCapturesGetPaddingInPointsNotPixels() {
        let size = BeautifyRenderer.outputSize(for: CGSize(width: 200, height: 100), scale: 2, style: BeautifyStyle(background: .solid(red), padding: 10))
        #expect(size == CGSize(width: 240, height: 140))
    }

    @Test func anAspectRatioGrowsTheCanvas() {
        let style = BeautifyStyle(background: .solid(red), padding: 0, aspectRatio: 1)
        let size = BeautifyRenderer.outputSize(for: CGSize(width: 200, height: 100), scale: 1, style: style)
        #expect(size == CGSize(width: 200, height: 200))
    }

    @Test func aPlainStyleLeavesThePictureAlone() throws {
        let image = blank()
        #expect(try #require(BeautifyRenderer.render(image, scale: 1, style: BeautifyStyle())) === image)
    }

    @Test func everyLookRenders() throws {
        for look in BeautifyStyle.looks {
            #expect(BeautifyRenderer.render(blank(80, 50), scale: 1, style: look.style) != nil, "\(look.name)")
        }
    }

    @Test func beautifyDoesNotChangeWhatSelectionsAndTextReadingSee() {
        let doc = EditorDocument(original: CapturedImage(cgImage: blank(40, 30), scale: 1), title: "t")
        doc.setBeautify(BeautifyStyle(background: .solid(red), padding: 20))
        #expect(doc.flattenedImage().cgImage.width == 40)
        #expect(doc.exportImage().cgImage.width == 80)
    }
}

struct PrivacyScannerTests {
    private func words(_ line: String, y: CGFloat = 10) -> [DetectedWord] {
        var x: CGFloat = 5
        let lineRect = CGRect(x: 5, y: y, width: CGFloat(line.count) * 8, height: 12)
        return line.split(separator: " ").map { part in
            defer { x += CGFloat(part.count + 1) * 8 }
            return DetectedWord(text: String(part), rect: CGRect(x: x, y: y, width: CGFloat(part.count) * 8, height: 12), lineRect: lineRect)
        }
    }
    private func scan(_ line: String, _ categories: Set<PrivacyCategory> = Set(PrivacyCategory.allCases)) -> [PrivacyFinding] {
        PrivacyScanner.matches(in: words(line), categories: categories)
    }

    @Test func findsEmails() {
        let found = scan("Contact maya.l@example.com today", [.email])
        #expect(found.count == 1 && found[0].text == "maya.l@example.com" && found[0].category == .email)
    }

    @Test func aPhoneNumberSplitOverWordsIsOneFindingCoveringAllOfThem() {
        let found = scan("Call +46 70 123 45 67 now", [.phone])
        #expect(found.count == 1)
        #expect(found[0].rects.count == 5)
    }

    @Test func onlyRealCardNumbersCount() {
        #expect(scan("Card 4242 4242 4242 4242", [.card]).count == 1)
        #expect(scan("Order 1234 5678 9012 3456", [.card]).isEmpty)          // fails the Luhn check
    }

    @Test func aCardIsNotAlsoAPhone() {
        let found = scan("4242 4242 4242 4242")
        #expect(found.map(\.category) == [.card])
    }

    @Test func datesAreNotPhoneNumbers() {
        #expect(scan("Sent 2026-12-03 ok", [.phone]).isEmpty)
        #expect(scan("Version 1.2.3", [.phone]).isEmpty)
    }

    @Test func findsApiKeys() {
        #expect(scan("sk_live_51Nq8x2KJd93LmPz0aT", [.key]).count == 1)
        #expect(scan("AKIAIOSFODNN7EXAMPLE", [.key]).count == 1)
        #expect(scan("ghp_abcdefghijklmnopqrstuvwxyz0123456789", [.key]).count == 1)
        #expect(scan("nw_live_8fK2mQ9xTz41LcVb7sRaYp03", [.key]).count == 1)
        #expect(scan("whsec_4Jd9Pq27XnT0cVuB6eMk", [.key]).count == 1)
        #expect(scan("my_test_value", [.key]).isEmpty, "a short word with underscores is not a key")
        #expect(scan("hello world", [.key]).isEmpty)
    }

    @Test func offCategoriesAreNotReported() {
        #expect(scan("maya.l@example.com", [.phone]).isEmpty)
    }

    @Test func lunCheck() {
        #expect(PrivacyScanner.isCardNumber("4242424242424242"))
        #expect(!PrivacyScanner.isCardNumber("4242424242424243"))
        #expect(!PrivacyScanner.isCardNumber("12345"))
    }

    @Test func cardsAreOffByDefaultForNamesOnly() {
        #expect(PrivacyCategory.allCases.filter { !$0.onByDefault } == [.name])
    }
}

@MainActor struct ProjectFileTests {
    @Test func aProjectComesBackWithEverythingEditable() throws {
        let doc = EditorDocument(original: CapturedImage(cgImage: blank(50, 40), scale: 2), title: "Shot")
        doc.apply(.rotate(quarterTurns: 1))
        doc.addAnnotation(Annotation(shape: RectangleShape(rect: CGRect(x: 4, y: 4, width: 10, height: 10)), style: .default, rotation: 0.3))
        doc.addAnnotation(Annotation(shape: StampShape(rect: CGRect(x: 1, y: 1, width: 8, height: 8), content: .symbol("star")), style: .default))
        doc.setAdjustments(ImageAdjustments(contrast: 20))
        doc.setBeautify(BeautifyStyle(background: .solid(red), padding: 12))
        doc.setMeasurementScale(MeasurementScale(unit: .mm, unitsPerPixel: 0.25))

        let reopened = try EditorDocument.project(from: try doc.projectData())
        #expect(reopened.title == "Shot")
        #expect(reopened.original.scale == 2)
        #expect(reopened.workingImage.cgImage.width == 40 && reopened.workingImage.cgImage.height == 50)
        #expect(reopened.annotations.count == 2)
        #expect(abs(reopened.annotations[0].rotation - 0.3) < 1e-9)
        #expect(reopened.adjustments == doc.adjustments)
        #expect(reopened.beautify == doc.beautify)
        #expect(reopened.measurementScale == doc.measurementScale)
        #expect(!reopened.canUndo)
    }

    @Test func otherFilesAreNotProjects() {
        #expect(throws: ProjectFileError.notAProject) { try ProjectFile.decode(Data("hello".utf8)) }
        #expect(throws: ProjectFileError.notAProject) { try ProjectFile.decode(Data("{\"format\":\"nope\",\"version\":1,\"originalPNG\":\"\"}".utf8)) }
    }

    @Test func aNewerFileIsRefusedNotMangled() throws {
        let doc = EditorDocument(original: CapturedImage(cgImage: blank(), scale: 1), title: "t")
        var json = try #require(String(data: try doc.projectData(), encoding: .utf8))
        json = json.replacingOccurrences(of: "\"version\":1", with: "\"version\":99")
        #expect(throws: ProjectFileError.newerVersion(99)) { try ProjectFile.decode(Data(json.utf8)) }
    }

    @Test func unknownAnnotationTypesAreKeptNotDropped() throws {
        let doc = EditorDocument(original: CapturedImage(cgImage: blank(), scale: 1), title: "t")
        doc.addAnnotation(Annotation(shape: UnknownShape(storedType: "future", storedPayload: Data("{}".utf8)), style: .default))
        let back = try EditorDocument.project(from: try doc.projectData())
        #expect(back.annotations[0].shape.shapeType == "future")
    }

    @Test func projectsAreRecognisedWithoutParsingThem() throws {
        let doc = EditorDocument(original: CapturedImage(cgImage: blank(), scale: 1), title: "t")
        #expect(ProjectFile.looksLikeProject(try doc.projectData()))
        #expect(!ProjectFile.looksLikeProject(Data("\u{89}PNG....".utf8)))
    }
}

@MainActor struct BackgroundMaskTests {
    private func maskPNG(_ w: Int, _ h: Int, keep: CGRect) -> Data {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                            bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        ctx.setFillColor(gray: 0, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(gray: 1, alpha: 1); ctx.fill(keep)
        let data = NSMutableData()
        let dest = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
        CGImageDestinationFinalize(dest)
        return data as Data
    }

    @Test func theMaskKeepsTheSubjectAndClearsTheRest() throws {
        let image = blank(20, 20, color: red)
        let out = try #require(ImageOperation.maskBackground(mask: maskPNG(20, 20, keep: CGRect(x: 5, y: 5, width: 10, height: 10)), fill: .clear).apply(to: image))
        #expect(px(out, 10, 10) == [255, 0, 0, 255])
        #expect(px(out, 1, 1)[3] == 0)
    }

    @Test func theRemovedAreaCanBeFilledWithAColour() throws {
        let image = blank(20, 20, color: red)
        let blue = RGBAColor(red: 0, green: 0, blue: 1)
        let out = try #require(ImageOperation.maskBackground(mask: maskPNG(20, 20, keep: CGRect(x: 5, y: 5, width: 10, height: 10)), fill: blue).apply(to: image))
        #expect(px(out, 1, 1) == [0, 0, 255, 255])
    }

    @Test func aBackgroundCutIsOneUndoStep() throws {
        let doc = EditorDocument(original: CapturedImage(cgImage: blank(20, 20, color: red), scale: 1), title: "t")
        doc.apply(.maskBackground(mask: maskPNG(20, 20, keep: CGRect(x: 5, y: 5, width: 10, height: 10)), fill: .clear))
        #expect(px(doc.workingImage.cgImage, 1, 1)[3] == 0)
        doc.undo()
        #expect(px(doc.workingImage.cgImage, 1, 1) == [255, 0, 0, 255])
    }
}

struct ObjectTransformTests {
    private func box() -> Annotation {
        Annotation(shape: RectangleShape(rect: CGRect(x: 10, y: 10, width: 20, height: 8)), style: .default)
    }

    @Test func aTurnedObjectResizesAlongItsOwnEdgesKeepingTheFarSideFixed() {
        let a = box().rotated(to: .pi / 2)
        let farBefore = ObjectTransform.handlePoint(.left, of: a)
        let grabbed = ObjectTransform.handlePoint(.right, of: a)
        let resized = ObjectTransform.resized(a, handle: .right, pointer: CGPoint(x: grabbed.x, y: grabbed.y + 10))
        let r = (resized.shape as! RectangleShape).rect
        #expect(abs(r.width - 30) < 0.01 && abs(r.height - 8) < 0.01)
        let farAfter = ObjectTransform.handlePoint(.left, of: resized)
        #expect(abs(farAfter.x - farBefore.x) < 0.01 && abs(farAfter.y - farBefore.y) < 0.01)
        #expect(resized.rotation == a.rotation)
    }

    @Test func anUprightObjectResizesLikeBefore() {
        let resized = ObjectTransform.resized(box(), handle: .bottomRight, pointer: CGPoint(x: 40, y: 28))
        #expect((resized.shape as! RectangleShape).rect == CGRect(x: 10, y: 10, width: 30, height: 18))
    }

    @Test func theTurnHandleSitsAboveAnUprightObjectAndFollowsATurn() {
        let up = ObjectTransform.rotationHandle(of: box(), distance: 20)
        #expect(abs(up.x - 20) < 0.01 && abs(up.y - (-10)) < 0.01)
        let right = ObjectTransform.rotationHandle(of: box().rotated(to: .pi / 2), distance: 20)
        #expect(abs(right.x - 44) < 0.01 && abs(right.y - 14) < 0.01)
    }

    @Test func draggingTheTurnHandleSetsTheAngle() {
        let a = box()
        #expect(abs(ObjectTransform.angle(of: a, towards: CGPoint(x: 80, y: 14), snap: false) - .pi / 2) < 1e-9)    // to the right: 90°
        #expect(abs(ObjectTransform.angle(of: a, towards: CGPoint(x: 20, y: -50), snap: false)) < 1e-9)            // straight up: 0°
        let near = ObjectTransform.angle(of: a, towards: CGPoint(x: 80, y: 10), snap: true)                         // about 86°, snapped to 90°
        #expect(abs(near - .pi / 2) < 1e-9)
    }

    @Test func aHandleIsFoundWhereItShowsOnATurnedObject() {
        let a = box().rotated(to: .pi / 2)
        let spot = ObjectTransform.handlePoint(.topLeft, of: a)
        #expect(ObjectTransform.handle(at: spot, of: a, tolerance: 2) == .topLeft)
        #expect(ObjectTransform.handle(at: CGPoint(x: 10, y: 10), of: a, tolerance: 2) == nil)     // where it used to be
    }
}

struct RedactionPlanTests {
    private let cover = RGBAColor(red: 0, green: 0, blue: 0)

    @Test func everyWordOfAFindingGetsACover() {
        let finding = PrivacyFinding(category: .phone, text: "+46 70", rects: [CGRect(x: 10, y: 10, width: 40, height: 12), CGRect(x: 56, y: 10, width: 30, height: 12)])
        let covers = RedactionPlan.annotations(for: [finding], mode: .solid, strengthLevel: 1, cover: cover)
        #expect(covers.count == 2)
        #expect(covers.allSatisfy { $0.shape is RedactBrushShape && $0.style.redaction == .solid })
    }

    @Test func aSolidCoverActuallyHidesTheText() throws {
        let image = {
            let ctx = CGContext(data: nil, width: 100, height: 40, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 0, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 40))
            return ctx.makeImage()!
        }()
        let finding = PrivacyFinding(category: .email, text: "x", rects: [CGRect(x: 20, y: 14, width: 60, height: 12)])
        let covers = RedactionPlan.annotations(for: [finding], mode: .solid, strengthLevel: 1, cover: cover)
        let out = try #require(AnnotationRenderer.render(covers, onto: image))
        func pixel(_ x: Int, _ y: Int) -> [Int] {
            var data = [UInt8](repeating: 0, count: 4)
            let ctx = CGContext(data: &data, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(out, in: CGRect(x: -x, y: -(40 - 1 - y), width: 100, height: 40))
            return data.map(Int.init)
        }
        #expect(pixel(50, 20) == [0, 0, 0, 255])        // covered
        #expect(pixel(5, 5)[0] > 250 && pixel(5, 5)[1] > 240 && pixel(5, 5)[2] < 5)      // the rest untouched
    }

    @Test func aFaceGetsOneRoundCover() {
        let finding = PrivacyFinding(category: .face, text: "Face", rects: [CGRect(x: 10, y: 10, width: 40, height: 50)])
        let covers = RedactionPlan.annotations(for: [finding], mode: .blur, strengthLevel: 2, cover: cover)
        #expect(covers.count == 1)
        #expect((covers[0].shape as? RedactBrushShape)?.points.count == 1)
        #expect(covers[0].style.lineWidth >= 50)
    }

    @Test func strongerLevelsBlurMore() {
        #expect(RedactionPlan.strength(for: .blur, level: 0) < RedactionPlan.strength(for: .blur, level: 2))
        #expect(RedactionPlan.strength(for: .pixelate, level: 0) < RedactionPlan.strength(for: .pixelate, level: 2))
    }

    @Test func emptyRectsAreSkipped() {
        let finding = PrivacyFinding(category: .key, text: "k", rects: [CGRect(x: 0, y: 0, width: 0, height: 0)])
        #expect(RedactionPlan.annotations(for: [finding], mode: .solid, strengthLevel: 0, cover: cover).isEmpty)
    }
}

@MainActor
struct CutoutMaskTests {
    private func png(_ w: Int, _ h: Int, keep: CGRect) -> Data {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        ctx.setFillColor(gray: 0, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(gray: 1, alpha: 1); ctx.fill(keep)
        let data = NSMutableData()
        let dest = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil); CGImageDestinationFinalize(dest)
        return data as Data
    }
    private func photo() -> CGImage { blank(40, 40, color: RGBAColor(red: 1, green: 0, blue: 0)) }

    @Test func theAutomaticMaskCutsTheSubjectOut() throws {
        let mask = try #require(CutoutMask(png: png(40, 40, keep: CGRect(x: 10, y: 10, width: 20, height: 20)), width: 40, height: 40))
        let out = try #require(mask.apply(to: photo(), fill: .clear, feather: 0))
        #expect(px(out, 20, 20) == [255, 0, 0, 255])
        #expect(px(out, 2, 2)[3] == 0)
    }

    @Test func theKeepBrushAddsBackAndTheEraseBrushTakesAway() throws {
        // The kept square is at the top (y from the top 5...15); paint Keep at the bottom and Erase across the square.
        let mask = try #require(CutoutMask(png: png(40, 40, keep: CGRect(x: 10, y: 25, width: 20, height: 10)), width: 40, height: 40))
        mask.paint(from: CGPoint(x: 5, y: 5), to: CGPoint(x: 15, y: 5), diameter: 6, keep: true)
        mask.paint(from: CGPoint(x: 10, y: 30), to: CGPoint(x: 30, y: 30), diameter: 8, keep: false)
        let out = try #require(mask.apply(to: photo(), fill: .clear, feather: 0))
        #expect(px(out, 10, 5)[3] == 255)          // painted back in at the top
        #expect(px(out, 20, 30)[3] == 0)           // painted away in the middle of the old subject
    }

    @Test func startOverReturnsToTheDetectedSubject() throws {
        let mask = try #require(CutoutMask(png: png(40, 40, keep: CGRect(x: 10, y: 10, width: 20, height: 20)), width: 40, height: 40))
        let before = mask.keptFraction
        mask.paint(from: CGPoint(x: 0, y: 20), to: CGPoint(x: 40, y: 20), diameter: 40, keep: true)
        #expect(mask.keptFraction > before)
        mask.reset()
        #expect(abs(mask.keptFraction - before) < 0.01)
    }

    @Test func smoothingSoftensTheEdge() throws {
        let mask = try #require(CutoutMask(png: png(40, 40, keep: CGRect(x: 10, y: 10, width: 20, height: 20)), width: 40, height: 40))
        let soft = try #require(mask.apply(to: photo(), fill: .clear, feather: 4))
        let edge = px(soft, 10, 20)[3]
        #expect(edge > 0 && edge < 255)
    }

    @Test func aMaskOfAnotherSizeIsScaledToThePicture() throws {
        let mask = try #require(CutoutMask(png: png(10, 10, keep: CGRect(x: 2, y: 2, width: 6, height: 6)), width: 40, height: 40))
        let out = try #require(mask.apply(to: photo(), fill: .clear, feather: 0))
        #expect(px(out, 20, 20)[3] == 255 && px(out, 1, 1)[3] == 0)
    }

    @Test func theBakedMaskRoundTripsThroughTheOperation() throws {
        let mask = try #require(CutoutMask(png: png(40, 40, keep: CGRect(x: 10, y: 10, width: 20, height: 20)), width: 40, height: 40))
        let data = try #require(mask.pngData(feather: 0))
        let out = try #require(ImageOperation.maskBackground(mask: data, fill: RGBAColor(red: 0, green: 0, blue: 1)).apply(to: photo()))
        #expect(px(out, 2, 2) == [0, 0, 255, 255] && px(out, 20, 20) == [255, 0, 0, 255])
    }
}


@MainActor
struct WindowFrameAndLabelTests {
    @Test func everyFrameRendersWithItsOwnTitleBar() throws {
        for frame in BeautifyFrame.allCases where frame != .none {
            let style = BeautifyStyle(background: .solid(red), padding: 10, cornerRadius: 0, shadow: .off, frame: frame, windowTitle: "App", windowURL: "x.com")
            let out = try #require(BeautifyRenderer.render(blank(300, 100), scale: 1, style: style), "\(frame)")
            #expect(out.height > 100 + 20, "\(frame) added no title bar")
            // The bar is drawn in its own colour, not the page's white or the red background.
            #expect(px(out, 150, 10 + 3) != [255, 255, 255, 255] && px(out, 150, 10 + 3) != [255, 0, 0, 255], "\(frame)")
        }
    }

    @Test func darkFramesAreDarkAndLightOnesLight() throws {
        func barBrightness(_ frame: BeautifyFrame) throws -> Int {
            let style = BeautifyStyle(background: .solid(red), padding: 10, cornerRadius: 0, shadow: .off, frame: frame)
            return try px(#require(BeautifyRenderer.render(blank(300, 100), scale: 1, style: style)), 150, 10 + 3)[1]
        }
        for (dark, light) in [(BeautifyFrame.windowsDark, BeautifyFrame.windows), (.linuxDark, .linux), (.macDark, .mac)] {
            let (d, l) = (try barBrightness(dark), try barBrightness(light))
            #expect(d < 90 && l > 200, "\(dark) \(d) / \(light) \(l)")
        }
    }

    @Test func framesAreGroupedByTheSystemTheyBelongTo() {
        #expect(BeautifyFrame.frames(in: .windows) == [.windows, .windowsDark])
        #expect(BeautifyFrame.frames(in: .linux) == [.linux, .linuxDark])
        #expect(BeautifyFrame.frames(in: .macOS) == [.mac, .macDark])
        #expect(Set(BeautifyFrame.allCases.map(\.family)).count == BeautifyFrame.Family.allCases.count)
    }

    @Test func aMeasurementLabelCanBeDraggedAndKeepsItsPlace() throws {
        let ruler = MeasureShape(start: CGPoint(x: 50, y: 100), end: CGPoint(x: 250, y: 100))
        let style = AnnotationStyle(strokeColor: red, lineWidth: 3, fontSize: 28)
        let home = ruler.labelRect(style: style)
        let moved = ruler.movingLabel(by: CGSize(width: 40, height: 60))
        #expect(abs(moved.labelRect(style: style).midX - (home.midX + 40)) < 0.01 && abs(moved.labelRect(style: style).midY - (home.midY + 60)) < 0.01)
        let back = Annotation(record: try Annotation(shape: moved, style: style).record())
        #expect((back.shape as? MeasureShape)?.labelOffset == CGPoint(x: 40, y: 60))
        // Old files without an offset still open.
        let old = Data(#"{"start":[0,0],"end":[10,0],"scale":{"unit":"px","unitsPerPixel":1}}"#.utf8)
        #expect((try? JSONDecoder().decode(MeasureShape.self, from: old))?.labelOffset == .zero)
    }

    @Test func theLabelIsGrabbedWhereItShows() {
        let ruler = MeasureShape(start: CGPoint(x: 50, y: 100), end: CGPoint(x: 250, y: 100)).movingLabel(by: CGSize(width: 0, height: 80))
        let style = AnnotationStyle(strokeColor: red, lineWidth: 3, fontSize: 28)
        let box = ruler.labelRect(style: style)
        #expect(ruler.hitTest(CGPoint(x: box.midX, y: box.midY), style: style, tolerance: 2))
        #expect(!ruler.hitTest(CGPoint(x: 150, y: 130), style: style, tolerance: 2))      // empty space between the ruler and the label
    }

    @Test func aLabelDragIsOneUndoStepOnTheDocument() {
        let doc = EditorDocument(original: CapturedImage(cgImage: blank(300, 200), scale: 1), title: "t")
        let a = Annotation(shape: MeasureShape(start: CGPoint(x: 20, y: 100), end: CGPoint(x: 200, y: 100)), style: AnnotationStyle(strokeColor: red, lineWidth: 3))
        doc.addAnnotation(a)
        let moved = Annotation(id: a.id, shape: (a.shape as! MeasureShape).movingLabel(by: CGSize(width: 10, height: 30)), style: a.style)
        doc.updateAnnotations([moved], name: "Move Label")
        #expect((doc.annotations[0].shape as! MeasureShape).labelOffset == CGPoint(x: 10, y: 30))
        doc.undo()
        #expect((doc.annotations[0].shape as! MeasureShape).labelOffset == .zero)
    }

    @Test func everyUnitReadsTheSameDistanceConsistently() throws {
        // 254 px at 25.4 px per inch is exactly 10 inches = 254 mm = 25.4 cm = 720 pt = 0.833 ft = 0.254 m.
        let base = try #require(MeasurementScale.calibrated(pixels: 254, length: 10, unit: .in))
        let expected: [MeasureUnit: String] = [.in: "10.0 in", .mm: "254 mm", .cm: "25.4 cm", .pt: "720 pt", .ft: "0.833 ft", .m: "0.254 m"]
        for (unit, label) in expected { #expect(base.converted(to: unit).label(forPixels: 254) == label, "\(unit)") }
    }

    @Test func withNoCalibrationAUnitIsAnEstimateFromTheScreenAndSaysSo() {
        // A Retina capture has 144 pixels to the inch (72 points × 2): 144 px is one inch.
        let inches = MeasurementScale.estimated(unit: .in, pixelsPerPoint: 2)
        #expect(inches.label(forPixels: 144) == "≈ 1.00 in")
        #expect(MeasurementScale.estimated(unit: .cm, pixelsPerPoint: 2).label(forPixels: 144) == "≈ 2.54 cm")
        #expect(MeasurementScale.estimated(unit: .px, pixelsPerPoint: 2) == .pixels)
        // Measuring something real replaces the guess with an exact reading.
        let real = MeasurementScale.calibrated(pixels: 144, length: 2, unit: .in)!
        #expect(!real.isEstimate && real.label(forPixels: 144) == "2.00 in")
    }

    @Test func theEstimateFlagSurvivesConversionAndOldFiles() throws {
        let est = MeasurementScale.estimated(unit: .in, pixelsPerPoint: 2)
        #expect(est.converted(to: .cm).isEstimate)
        let old = Data(#"{"unit":"mm","unitsPerPixel":0.5}"#.utf8)
        #expect(try JSONDecoder().decode(MeasurementScale.self, from: old).isEstimate == false)
    }
}

@MainActor
struct ObjectSizingTests {
    @Test func aStampTakesTheNewSizeKeepingItsShapeAndCentre() {
        var a = Annotation(shape: StampShape(rect: CGRect(x: 100, y: 100, width: 80, height: 40), content: .emoji("🔥")), style: .default)
        a.style.fontSize = 160
        let r = (ObjectSizing.refit(a).shape as! StampShape).rect
        #expect(r.width == 160 && r.height == 80 && r.midX == 140 && r.midY == 120)
    }

    @Test func aNumberTakesTheRadiusThatPlacingItWouldGive() {
        var a = Annotation(shape: StepShape(center: CGPoint(x: 50, y: 50), radius: 20, number: 3), style: .default)
        a.style.fontSize = 50
        let s = ObjectSizing.refit(a).shape as! StepShape
        #expect(s.radius == 45 && s.number == 3 && s.center == CGPoint(x: 50, y: 50))
    }

    @Test func currentSizeReadsTheRealGeometry() {
        #expect(ObjectSizing.currentSize(of: Annotation(shape: StampShape(rect: CGRect(x: 0, y: 0, width: 30, height: 90), content: .symbol("star")), style: .default)) == 90)
        #expect(ObjectSizing.currentSize(of: Annotation(shape: StepShape(center: .zero, radius: 18, number: 1), style: .default)) == 20)
        #expect(ObjectSizing.currentSize(of: Annotation(shape: RectangleShape(rect: .zero), style: .default)) == nil)
    }

    @Test func textGrowsToHoldItsWords() {
        var a = Annotation(shape: TextShape(rect: CGRect(x: 10, y: 10, width: 200, height: 50), text: "A line of words that wraps around"), style: .default)
        a.style.fontSize = 24
        let small = (ObjectSizing.refit(a).shape as! TextShape).rect
        a.style.fontSize = 72
        let big = (ObjectSizing.refit(a).shape as! TextShape).rect
        #expect(big.height > small.height * 2 && big.width == 200 && big.origin == small.origin)
    }

    @Test func shapesWithoutASizeAreLeftAsTheyAre() {
        let a = Annotation(shape: RectangleShape(rect: CGRect(x: 1, y: 2, width: 3, height: 4)), style: .default)
        #expect((ObjectSizing.refit(a).shape as! RectangleShape).rect == CGRect(x: 1, y: 2, width: 3, height: 4))
    }
}

@MainActor
struct EditableProjectSavingTests {
    private func folder() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("deck-tests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func savingAProjectRemembersItAndMarksTheDocumentSaved() throws {
        let dir = folder(); defer { try? FileManager.default.removeItem(at: dir) }
        let doc = EditorDocument(original: CapturedImage(cgImage: blank(60, 40), scale: 1), title: "Draft")
        doc.addAnnotation(Annotation(shape: RectangleShape(rect: CGRect(x: 5, y: 5, width: 20, height: 10)), style: .default))
        #expect(doc.isDirty)
        let url = dir.appendingPathComponent("My shot.deck")
        try doc.saveProject(to: url)
        #expect(doc.projectURL == url && doc.title == "My shot" && !doc.isDirty)
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    @Test func aProjectOpensWithItsAnnotationsEditableAndSavesBackToTheSameFile() throws {
        let dir = folder(); defer { try? FileManager.default.removeItem(at: dir) }
        let doc = EditorDocument(original: CapturedImage(cgImage: blank(60, 40), scale: 2), title: "A")
        doc.addAnnotation(Annotation(shape: StampShape(rect: CGRect(x: 1, y: 1, width: 20, height: 20), content: .emoji("🔥")), style: .default, rotation: 0.4))
        let url = dir.appendingPathComponent("A.deck")
        try doc.saveProject(to: url)

        let reopened = try EditorDocument.openProject(at: url)
        #expect(reopened.projectURL == url && reopened.title == "A" && reopened.fileURL == nil && !reopened.isDirty)
        #expect(reopened.annotations.count == 1 && abs(reopened.annotations[0].rotation - 0.4) < 1e-9)
        // Change something, save back, reopen: the change is there and nothing else was created.
        reopened.addAnnotation(Annotation(shape: EllipseShape(rect: CGRect(x: 30, y: 10, width: 10, height: 10)), style: .default))
        #expect(reopened.isDirty)
        try reopened.saveProject(to: reopened.projectURL!)
        #expect(!reopened.isDirty)
        #expect(try EditorDocument.openProject(at: url).annotations.count == 2)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["A.deck"])
    }

    @Test func aBrokenOrForeignFileIsRefusedNotOpenedAsEmpty() throws {
        let dir = folder(); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("x.deck")
        try Data("not a project".utf8).write(to: url)
        #expect(throws: (any Error).self) { try EditorDocument.openProject(at: url) }
    }

    @Test func aFreeNameIsFoundWithoutOverwriting() throws {
        let dir = folder(); defer { try? FileManager.default.removeItem(at: dir) }
        let first = EditorDocument.freeProjectURL(named: "Shot", in: dir)
        #expect(first.lastPathComponent == "Shot.deck")
        try Data().write(to: first)
        #expect(EditorDocument.freeProjectURL(named: "Shot", in: dir).lastPathComponent == "Shot 2.deck")
        try Data().write(to: dir.appendingPathComponent("Shot 2.deck"))
        #expect(EditorDocument.freeProjectURL(named: "Shot", in: dir).lastPathComponent == "Shot 3.deck")
    }

    @Test func theAppRegistersTheDeckFileTypeSoFinderOpensItWithCaptureDeck() throws {
        let plist = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Packaging/Info.plist")
        let info = try #require(PropertyListSerialization.propertyList(from: Data(contentsOf: plist), format: nil) as? [String: Any])
        let types = try #require(info["UTExportedTypeDeclarations"] as? [[String: Any]])
        let project = try #require(types.first { $0["UTTypeIdentifier"] as? String == "app.capturedeck.project" })
        let tags = project["UTTypeTagSpecification"] as? [String: Any]
        #expect((tags?["public.filename-extension"] as? [String])?.contains(ProjectFile.fileExtension) == true)
        let docs = try #require(info["CFBundleDocumentTypes"] as? [[String: Any]])
        #expect(docs.contains { ($0["LSItemContentTypes"] as? [String])?.contains("app.capturedeck.project") == true && $0["CFBundleTypeRole"] as? String == "Editor" })
    }
}

@MainActor
struct ProjectRedactionWarningTests {
    @Test func aPictureThatHidesDetailsIsRecognised() {
        let doc = EditorDocument(original: CapturedImage(cgImage: blank(60, 40), scale: 1), title: "t")
        #expect(!doc.containsRedactions)
        doc.addAnnotation(Annotation(shape: RectangleShape(rect: CGRect(x: 1, y: 1, width: 5, height: 5)), style: .default))
        #expect(!doc.containsRedactions, "a plain rectangle hides nothing")
        for shape in [BlurShape(rect: CGRect(x: 0, y: 0, width: 9, height: 9)) as any AnnotationShape, PixelateShape(rect: CGRect(x: 0, y: 0, width: 9, height: 9)),
                      RedactBrushShape(points: [CGPoint(x: 2, y: 2), CGPoint(x: 20, y: 2)])] {
            let d = EditorDocument(original: CapturedImage(cgImage: blank(60, 40), scale: 1), title: "t")
            d.addAnnotation(Annotation(shape: shape, style: .default))
            #expect(d.containsRedactions, "\(shape.shapeType)")
        }
    }

    @Test func theProjectReallyHoldsTheOriginalSoTheWarningIsTrue() throws {
        // Hide a red square, save the project, and the unhidden red is still inside it.
        let doc = EditorDocument(original: CapturedImage(cgImage: blank(60, 40, color: red), scale: 1), title: "t")
        doc.addAnnotation(Annotation(shape: RedactBrushShape(points: [CGPoint(x: 5, y: 20), CGPoint(x: 55, y: 20)]),
                                     style: AnnotationStyle(strokeColor: .black, lineWidth: 60, redaction: .solid)))
        #expect(px(doc.flattenedImage().cgImage, 30, 20) == [0, 0, 0, 255], "the exported picture is covered")
        let back = try EditorDocument.project(from: try doc.projectData())
        #expect(px(back.original.cgImage, 30, 20) == [255, 0, 0, 255], "but the project still holds the original")
    }
}
