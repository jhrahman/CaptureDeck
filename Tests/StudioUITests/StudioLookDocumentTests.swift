import CoreGraphics
import Foundation
import StudioEngine
import Testing
@testable import StudioUI

@MainActor
struct StudioLookDocumentTests {
    @Test func cropRotateAndSizeAreUndoableAndSaved() async throws {
        let store = StudioProjectStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("studio-look-\(UUID().uuidString)"))
        let document = try await openDocument(store: store)
        #expect(document.isCopied)
        document.setCanvas(.shape("9:16", ratio: 9.0 / 16, video: document.videoSize))
        #expect(await waitUntil { document.videoSize == CGSize(width: 540, height: 960) })
        #expect(!document.isCopied && document.hasEdits)
        document.rotate(clockwise: true)
        #expect(document.activeLook.turns == 1)
        document.setLook("Zoom") { $0.zoom = 2 }
        document.undo()
        #expect(document.activeLook.zoom == 1 && document.activeLook.turns == 1)
        document.redo()
        #expect(document.activeLook.zoom == 2)
        document.close()
        let again = try await openDocument(store: store)
        #expect(again.sequence.canvas?.name == "9:16")
        #expect(again.activeLook.turns == 1 && again.activeLook.zoom == 2)
        again.setCanvas(nil); again.resetLook()
        #expect(again.isCopied && !again.hasEdits)
        again.close()
    }

    @Test func aWholeVisitToTheCropBoxIsOneStep() async throws {
        let document = try await openDocument()
        document.panel = .picture
        document.beginCrop()
        #expect(document.cropEditing != nil)
        for step in 1...20 { document.setCrop(CGRect(x: 0, y: 0, width: 1 - Double(step) * 0.02, height: 1)) }
        #expect(document.historyPosition == 0)
        document.endCrop()
        #expect(document.historyPosition == 1)
        #expect(abs(document.activeLook.crop.width - 0.6) < 1e-6)
        document.undo()
        #expect(document.activeLook.isPlain)
        // Undo while the box is up closes it first.
        document.beginCrop()
        document.setCrop(CGRect(x: 0, y: 0, width: 0.5, height: 1))
        document.undo()
        #expect(document.cropEditing == nil && document.activeLook.isPlain)
        document.close()
    }

    @Test func eachSplitPieceHasItsOwnLookAndOneCanBeGivenToAll() async throws {
        let document = try await openDocument()
        document.seek(toSource: 3); document.split()
        document.selectedClip = document.timeline.clips[1]
        document.flip(horizontal: true)
        #expect(document.sequence.looks.look(at: 1).isPlain)
        #expect(document.sequence.looks.look(at: 4).flipHorizontal)
        // Moving the piece takes its look along.
        document.movePiece(document.timeline.clips[1], to: 0)
        #expect(document.sequence.looks.look(at: 1).flipHorizontal)
        #expect(document.sequence.looks.look(at: 4).isPlain)
        document.applyLookToAllClips()
        #expect(document.sequence.looks.look(at: 4).flipHorizontal)
        document.close()
    }

    @Test func draggingASliderDrawsLiveWithoutRebuildingTheVideo() async throws {
        let document = try await openDocument()
        document.panel = .picture
        document.prepareTool()
        #expect(await waitUntil { !document.isUpdating && document.liveLooks != nil })
        let item = document.player.currentItem
        document.beginGesture()
        for step in 1...25 { document.setLook("Zoom") { $0.zoom = 1 + Double(step) * 0.04 } }
        document.endGesture()
        #expect(document.player.currentItem === item, "the video was rebuilt while a slider was dragged")
        #expect(document.historyPosition == 1)
        document.close()
    }
}
