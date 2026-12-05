import AppKit
import CoreModels
import EditorEngine
import History
import Settings
import Testing
@testable import EditorUI

@MainActor
@Suite(.serialized)
struct HistoryHookTests {
    private func makeStore() -> EditorStore {
        _ = NSApplication.shared                       // the store builds the menu bar, which needs the application to exist
        let defaults = UserDefaults(suiteName: "HistoryHookTests.\(UUID().uuidString)")!
        let registry = SettingsRegistry([
            .init(id: "editor.askBeforeDiscard", section: .editor, title: "t", defaultValue: .bool(false), control: .toggle),
            .init(id: "editor.cropOnDrag", section: .editor, title: "t", defaultValue: .bool(true), control: .toggle),
            .init(id: "editor.selectAllOnOpen", section: .editor, title: "t", defaultValue: .bool(true), control: .toggle),
            .init(id: "editor.showSelectionSize", section: .editor, title: "t", defaultValue: .bool(true), control: .toggle),
            .init(id: "editor.defaultTool", section: .editor, title: "t", defaultValue: .string("rectSelect"), control: .hidden),
            .init(id: "capture.fileTemplate", section: .capture, title: "t", defaultValue: .string(""), control: .hidden),
            .init(id: "capture.saveFolder", section: .capture, title: "t", defaultValue: .string(""), control: .hidden),
        ])
        return EditorStore(settings: SettingsStore(registry: registry, defaults: defaults))
    }

    private func picture(historyID: UUID?) -> CapturedImage { UXSnapshotTests.sampleImage().withHistoryID(historyID) }

    @Test func theHistoryIdTravelsFromTheCaptureToTheDocument() {
        let id = UUID()
        let image = picture(historyID: id)
        #expect(image.withSource(nil).historyID == id, "making a copy without a source keeps it")
        #expect(EditorDocument(original: image, title: "t").historyID == nil, "a document only gets it when opened by the store")
    }

    @Test func closingAnEditorOffersItsDocumentToTheHistory() {
        let store = makeStore()
        var closed: [EditorDocument] = []
        store.documentWillClose = { closed.append($0) }
        let id = UUID()
        store.open(image: picture(historyID: id))
        let doc = try! #require(store.openDocumentsForTests.first)
        #expect(doc.historyID == id)
        doc.addAnnotation(Annotation(shape: RectangleShape(rect: CGRect(x: 10, y: 10, width: 50, height: 50)), style: .default))
        store.openControllersForTests.first?.window?.close()
        #expect(closed.count == 1 && closed.first?.historyID == id)
        #expect(closed.first?.hasEdits == true)
    }

    @Test func discardedEditsAreNotOffered() {
        let store = makeStore()
        var closed = 0
        store.documentWillClose = { _ in closed += 1 }
        store.open(image: picture(historyID: UUID()))
        let controller = try! #require(store.openControllersForTests.first)
        store.controllerDidClose(controller, keepEdits: false)
        #expect(closed == 0)
    }

    @Test func hasEditsReflectsRealChanges() {
        let doc = EditorDocument(original: UXSnapshotTests.sampleImage(), title: "t")
        #expect(!doc.hasEdits)
        doc.addAnnotation(Annotation(shape: RectangleShape(rect: CGRect(x: 1, y: 1, width: 20, height: 20)), style: .default))
        #expect(doc.hasEdits)
        doc.undo()
        #expect(!doc.hasEdits)
        doc.apply(.rotate(quarterTurns: 1))
        #expect(doc.hasEdits)
    }

    @Test func erasedAreasCountAsHiddenSoTheHistoryKeepsOnlyTheFinishedPicture() {
        let doc = EditorDocument(original: UXSnapshotTests.sampleImage(), title: "t")
        #expect(!doc.containsRedactions)
        doc.addAnnotation(Annotation(shape: SmartEraseShape(rect: CGRect(x: 5, y: 5, width: 30, height: 30)), style: .default))
        #expect(doc.containsRedactions)
    }

    @Test func editsSurviveTheTripThroughTheStoreAndBack() async throws {
        // The same steps the history takes: snapshot on the main thread, build the project elsewhere, store it, open it later.
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("hist-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = HistoryStore(directory: dir)
        let original = UXSnapshotTests.sampleImage()
        let png = try #require(HistoryImages.pngData(original.cgImage))
        let thumb = try #require(HistoryImages.thumbnailJPEG(original.cgImage))
        let entry = try await store.add(title: "Shot", width: original.cgImage.width, height: original.cgImage.height, png: png, thumbnail: thumb)

        let doc = EditorDocument(original: original, title: "Shot")
        doc.addAnnotation(Annotation(shape: RectangleShape(rect: CGRect(x: 20, y: 20, width: 80, height: 60)), style: .default))
        doc.addAnnotation(Annotation(shape: CurvedLineShape(points: [CGPoint(x: 10, y: 10), CGPoint(x: 60, y: 90), CGPoint(x: 120, y: 20)]), style: .default))
        let snapshot = try doc.projectSnapshot()
        let deck = try await Task.detached { try snapshot.encoded(originalPNG: Data(contentsOf: store.imageURL(entry.id))) }.value
        try await store.update(entry.id, png: nil, thumbnail: thumb, project: deck, width: nil, height: nil)

        let reopened = try EditorDocument.openProject(at: store.projectURL(entry.id))
        #expect(reopened.annotations.count == 2)
        #expect(reopened.annotations.contains { $0.shape is CurvedLineShape })
        #expect(await store.entry(entry.id)?.hasProject == true)
        #expect(reopened.original.cgImage.width == original.cgImage.width)
    }
}
