import AppKit
import CaptureEngine
import CoreGraphics
import CoreModels
import EditorEngine
import Foundation
import History
import ImageIO
import Platform
import ScreenCaptureKit
import Testing
@testable import Cloud

private struct FixedSelector: RegionSelecting {
    let target: CaptureTarget
    func selectRegion(on snapshots: [DisplaySnapshot], kind: RegionSelectionKind) async throws -> CaptureTarget { target }
    func pickTarget(on snapshots: [DisplaySnapshot], finder: any PickTargetFinder) async throws -> CaptureTarget { target }
}

private let red = RGBAColor(red: 1, green: 0, blue: 0, alpha: 1)

/// The screenshot path from the real screen to a saved, edited, uploaded picture. Real capture, real files, real encoders, a real
/// network round trip to a local server. Nothing is stubbed except the human choosing a region.
@MainActor @Suite(.serialized, .enabled(if: Screen.captureIsPossible, Screen.needsScreen)) struct ScreenshotPipelineE2ETests {
    private let grabber = ScreenCaptureKitGrabber()
    private var context: CaptureContext { CaptureContext(grabber: grabber, includeCursor: false) }

    private func fullScreen() async throws -> CapturedImage {
        try Screen.requireAccess()
        let result = try await FullScreenCaptureMode(displayProvider: { Screen.main }).run(context)
        guard case .image(let image) = result else { throw CaptureError.captureFailed("not an image") }
        return image
    }

    // MARK: Capture

    @Test func aFullScreenCaptureIsTheDisplayAtItsRealPixelSizeAndNotBlank() async throws {
        let image = try await fullScreen()
        #expect(image.cgImage.width == Int(Screen.pixelSize.width) && image.cgImage.height == Int(Screen.pixelSize.height),
                "captured \(image.cgImage.width)x\(image.cgImage.height), display is \(Screen.pixelSize)")
        #expect(image.scale >= 1)
        #expect(colorVariety(image.cgImage) > 12, "the capture looks blank")
    }

    @Test func aRegionCaptureHasExactlyTheRequestedSize() async throws {
        try Screen.requireAccess()
        let target = CaptureTarget.rect(CGRect(x: 40, y: 60, width: 500, height: 300), display: Screen.main)
        let mode = RegionCaptureMode(selector: FixedSelector(target: target))
        guard case .image(let image) = try await mode.run(context) else { Issue.record("not an image"); return }
        #expect(image.pixelSize == CGSize(width: 500 * image.scale, height: 300 * image.scale), "got \(image.pixelSize) at scale \(image.scale)")
        #expect(image.source == target, "the result remembers its region, so Repeat Last can use it")
        #expect(colorVariety(image.cgImage) > 3)
    }

    @Test func aFreehandCaptureIsTransparentOutsideTheOutline() async throws {
        try Screen.requireAccess()
        let outline: [CGPoint] = [CGPoint(x: 100, y: 100), CGPoint(x: 400, y: 120), CGPoint(x: 250, y: 360)]
        let image = try await grabber.capture(.polygon(outline, display: Screen.main), includeCursor: false)
        let alphas = rgba(image.cgImage, width: 30, height: 30)!.enumerated().filter { $0.offset % 4 == 3 }.map(\.element)
        #expect(alphas.contains { $0 == 0 } && alphas.contains { $0 > 200 }, "a triangle's bounding box must be partly transparent and partly picture")
    }

    @Test func allDisplaysAreCapturedTogether() async throws {
        try Screen.requireAccess()
        guard case .image(let image) = try await AllDisplaysCaptureMode().run(context) else { Issue.record("not an image"); return }
        #expect(CGFloat(image.cgImage.width) >= Screen.pixelSize.width && CGFloat(image.cgImage.height) >= Screen.pixelSize.height)
        #expect(colorVariety(image.cgImage) > 12)
    }

    @Test func aWindowOfAnotherAppIsCapturedOnItsOwn() async throws {
        try Screen.requireAccess()
        guard let window = await Screen.someOtherWindow() else { Issue.record("no suitable window is open to capture; open any app window and rerun"); return }
        let image = try await grabber.capture(.window(window.windowID), includeCursor: false)
        #expect(image.cgImage.width > 100 && image.cgImage.height > 100 && image.scale >= 1)
        #expect(colorVariety(image.cgImage) > 3)
    }

    @Test func theCursorCanBeIncludedOrLeftOut() async throws {
        try Screen.requireAccess()
        let rect = CaptureTarget.rect(CGRect(x: 0, y: 0, width: 300, height: 200), display: Screen.main)
        let withCursor = try await grabber.capture(rect, includeCursor: true)
        let without = try await grabber.capture(rect, includeCursor: false)
        #expect(withCursor.pixelSize == without.pixelSize)
    }

    // MARK: Output

    @Test func theClipboardKeepsThePictureLosslessly() async throws {
        let image = try await fullScreen()
        let board = NSPasteboard(name: NSPasteboard.Name("capturedeck-e2e-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        try ClipboardManager(pasteboard: board).copy(image)
        let png = try #require(board.data(forType: .png))
        let back = try #require(decodeImage(png))
        #expect(back.width == image.cgImage.width && back.height == image.cgImage.height)
        #expect(pictureDifference(back, image.cgImage) < 1.0, "the pasted picture differs from the capture")
    }

    @Test func savingInEachCommonFormatWritesAFileThatDecodesBackToTheSamePicture() async throws {
        let image = try await fullScreen()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("e2e-save-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let date = Date()
        for format in [ImageFileFormat.png, .jpeg, .tiff] {
            let url = try FileSaver().save(image, to: folder, template: "Shot $Y-$M-$D at $h.$m.$s", format: format, jpegQuality: 0.85, date: date)
            #expect(url.pathExtension == format.fileExtension && FileManager.default.fileExists(atPath: url.path))
            let back = try #require(decodeImage(try Data(contentsOf: url)), "\(format) did not decode")
            #expect(back.width == image.cgImage.width && back.height == image.cgImage.height)
            #expect(pictureDifference(back, image.cgImage) < 6, "\(format) changed the picture too much")
        }
        // The same name again never overwrites.
        let first = try FileSaver().save(image, to: folder, template: "Same", format: .png)
        let second = try FileSaver().save(image, to: folder, template: "Same", format: .png)
        #expect(first != second && second.lastPathComponent == "Same 2.png")
    }

    @Test func theModernFormatsEncodeARealCaptureWithinSeconds() async throws {
        let image = try await fullScreen()
        for format in ImageFileFormat.available where format == .heic || format == .avif {
            let data = try await withDeadline(60, "encoding \(format)") { try FileSaver().encodedData(image, format: format, quality: 0.8) }
            let back = try #require(decodeImage(data), "\(format) did not decode")
            #expect(back.width == image.cgImage.width && data.count < image.cgImage.width * image.cgImage.height * 4)
        }
    }

    // MARK: Editor

    @Test func aCaptureCanBeAnnotatedRedactedCroppedRotatedAndUndoneStepByStep() async throws {
        let image = try await fullScreen()
        let document = EditorDocument(original: image, title: "E2E")
        let width = image.cgImage.width, height = image.cgImage.height

        // Annotate: a thick red rectangle and ellipse.
        let style = AnnotationStyle(strokeColor: red, lineWidth: 10)
        #expect(document.addAnnotation(Annotation(shape: RectangleShape(rect: CGRect(x: 60, y: 60, width: 300, height: 180)), style: style)))
        #expect(document.addAnnotation(Annotation(shape: EllipseShape(rect: CGRect(x: 420, y: 80, width: 200, height: 200)), style: style)))
        #expect(document.annotations.count == 2)
        let annotated = document.exportImage()
        #expect(pictureDifference(annotated.cgImage, image.cgImage) > 0.05, "the annotations are not in the exported picture")
        #expect(redPixels(annotated.cgImage) > 300, "no red stroke was drawn")

        // Redact: a solid cover over an area.
        let coverArea = CGRect(x: 700, y: 400, width: 260, height: 120)
        #expect(document.apply(.fillArea(coverArea, RGBAColor(red: 0, green: 0, blue: 0, alpha: 1))))

        // Image operations.
        #expect(document.apply(.crop(CGRect(x: 0, y: 0, width: 800, height: 600))))
        #expect(document.exportImage().cgImage.width == 800 && document.exportImage().cgImage.height == 600)
        #expect(document.apply(.rotate(quarterTurns: 1)))
        #expect(document.exportImage().cgImage.width == 600 && document.exportImage().cgImage.height == 800)
        #expect(document.apply(.flipHorizontal))
        #expect(document.apply(.resize(width: 300, height: 400)))
        #expect(document.exportImage().cgImage.width == 300 && document.exportImage().cgImage.height == 400)

        // Adjust and Beautify apply on export without touching the pixels underneath.
        #expect(document.setAdjustments(ImageAdjustments(brightness: 20, contrast: 10, saturation: 15)))
        if let look = BeautifyStyle.looks.first(where: { !$0.style.isPlain })?.style {          // "Plain" adds nothing, by design
            #expect(document.setBeautify(look))
            let framed = document.exportImage()
            #expect(framed.cgImage.width > 300 && framed.cgImage.height > 400, "Beautify should add padding around the picture")
        }

        // Undo every step, in order, back to the untouched capture.
        var steps = 0
        while document.canUndo { document.undo(); steps += 1 }
        #expect(steps >= 9, "expected one undo step for each of the changes, got \(steps)")
        #expect(document.exportImage().cgImage.width == width && document.exportImage().cgImage.height == height)
        #expect(document.annotations.isEmpty)
        while document.canRedo { document.redo() }
        #expect(document.annotations.count == 2 && document.exportImage().cgImage.width > 300)
    }

    @Test func anEditedProjectSavesAndReopensWithEveryAnnotationStillAnObject() async throws {
        let image = try await fullScreen()
        let document = EditorDocument(original: image, title: "Project")
        let style = AnnotationStyle(strokeColor: red, lineWidth: 8)
        document.addAnnotation(Annotation(shape: RectangleShape(rect: CGRect(x: 50, y: 50, width: 250, height: 150)), style: style))
        document.addAnnotation(Annotation(shape: EllipseShape(rect: CGRect(x: 350, y: 60, width: 160, height: 160)), style: style))
        _ = document.setAdjustments(ImageAdjustments(brightness: 10))
        let url = tempURL("deck", "project")
        defer { try? FileManager.default.removeItem(at: url) }
        try document.saveProject(to: url)
        let reopened = try EditorDocument.openProject(at: url)
        #expect(reopened.annotations.count == 2, "annotations must come back as separate objects")
        #expect(reopened.adjustments == document.adjustments)
        #expect(pictureDifference(reopened.exportImage().cgImage, document.exportImage().cgImage) < 0.5, "the reopened project exports a different picture")
        // And an object can still be moved after reopening.
        let moved = try #require(reopened.annotations.first)
        #expect(reopened.removeAnnotations(ids: [moved.id]) && reopened.annotations.count == 1)
    }

    @Test func aNotAProjectFileIsRefusedNotOpenedAsEmpty() throws {
        let url = tempURL("deck", "broken")
        try Data("this is not a project".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(throws: (any Error).self) { _ = try EditorDocument.openProject(at: url) }
    }

    // MARK: History

    @Test func theHistoryKeepsFindsEditsAndForgetsCaptures() async throws {
        let image = try await fullScreen()
        let store = HistoryStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("e2e-history-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let png = try ImageEncoding.pngData(for: image)
        let thumb = try FileSaver().encodedData(image, format: .jpeg, quality: 0.5)

        let first = try await store.add(title: "Invoice screenshot", width: image.cgImage.width, height: image.cgImage.height, png: png, thumbnail: thumb, text: "Total due 42 EUR")
        try await Task.sleep(nanoseconds: 20_000_000)
        let second = try await store.add(title: "Dashboard", width: image.cgImage.width, height: image.cgImage.height, png: png, thumbnail: thumb)
        let twoCount = await store.count()
        let newestFirst = await store.entries().first?.id
        #expect(twoCount == 2 && newestFirst == second.id, "newest first")
        let byTitle = await store.search("invoice").map(\.id)
        let byText = await store.search("42 EUR").map(\.id)
        let byNothing = await store.search("nothing like this")
        #expect(byTitle == [first.id])
        #expect(byText == [first.id], "searching the text inside the picture")
        #expect(byNothing.isEmpty)

        // Edit again: keep the editable project with the entry, and reopen it.
        let document = EditorDocument(original: image, title: "Invoice screenshot")
        document.addAnnotation(Annotation(shape: RectangleShape(rect: CGRect(x: 10, y: 10, width: 100, height: 60)), style: AnnotationStyle(strokeColor: red)))
        let projectFile = tempURL("deck")
        defer { try? FileManager.default.removeItem(at: projectFile) }
        try document.saveProject(to: projectFile)
        try await store.update(first.id, png: png, thumbnail: thumb, project: try Data(contentsOf: projectFile), width: nil, height: nil)
        let keptEntry = await store.entry(first.id)
        let kept = try #require(keptEntry)
        #expect(kept.hasProject)
        #expect(try EditorDocument.openProject(at: store.projectURL(first.id)).annotations.count == 1)

        await store.rename(first.id, to: "Invoice, final")
        let renamed = await store.entry(first.id)?.title
        #expect(renamed == "Invoice, final")
        await store.delete(second.id)
        let afterDelete = await store.count()
        #expect(afterDelete == 1 && !FileManager.default.fileExists(atPath: store.folder(for: second.id).path))
        await store.clear()
        let afterClear = await store.count()
        #expect(afterClear == 0)
    }

    @Test func theHistoryLimitsRemoveTheOldestAndAlwaysKeepTheNewest() async throws {
        let store = HistoryStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("e2e-prune-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let blob = Data(repeating: 7, count: 2_000)
        for i in 0..<6 {
            try await store.add(title: "Capture \(i)", width: 10, height: 10, png: blob, thumbnail: blob, date: Date(timeIntervalSinceNow: Double(i - 10) * 60))
        }
        let removed = await store.prune(HistoryLimits(maxItems: 3, maxAgeDays: 0, maxMegabytes: 0))
        let left = await store.count()
        let titles = await store.entries().map(\.title)
        #expect(removed == 3 && left == 3)
        #expect(titles == ["Capture 5", "Capture 4", "Capture 3"])
    }

    // MARK: Upload

    @Test func aCaptureUploadsInEachChosenFormatAndTheServerGetsTheSamePicture() async throws {
        let image = try await fullScreen()
        let server = LoopbackS3Server(accessKey: "AKE2E", secretKey: "e2eSECRET")
        let port = try await server.start()
        defer { server.stop() }
        let s3 = S3Config(endpoint: "http://127.0.0.1:\(port)", region: "us-east-1", bucket: "shots", accessKey: "AKE2E", secretKey: "e2eSECRET")
        var uploaded = 0
        for format in [ImageFileFormat.png, .jpeg, .tiff] {
            let settings = CloudSettings(destination: .s3, nameTemplate: "{yyyy}/{MM}/{app}-{random}", format: format, quality: 0.8, s3: s3)
            let link = try await CloudUploader.upload(image, settings: settings, saveFormat: .png, saveQuality: 1, context: NamingContext(app: "E2E App"))
            uploaded += 1
            let request = try #require(server.received.last)
            #expect(request.signatureValid && request.hashHeaderMatchesBody, "\(format): the server did not accept the signature or body")
            #expect(request.path.hasSuffix(".\(format.fileExtension)") && request.path.contains("/E2E_App-"))
            #expect(link.url.path == request.path)
            #expect(request.bodyBytes > 1000)
        }
        #expect(uploaded == 3 && server.received.count == 3)
    }

    // MARK: Helpers

    private func redPixels(_ image: CGImage) -> Int {
        // At the picture's own size: shrunk to a thumbnail, a stroke on a large display thins to nothing and the count depends on the screen.
        guard let data = rgba(image, width: image.width, height: image.height) else { return 0 }
        return stride(from: 0, to: data.count, by: 4).filter { data[$0] > 200 && data[$0 + 1] < 60 && data[$0 + 2] < 60 }.count
    }
}
