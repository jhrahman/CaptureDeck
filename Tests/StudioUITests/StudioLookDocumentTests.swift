import AVFoundation
import AppKit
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

@MainActor
struct StudioEffectDocumentTests {
    @Test func colourChangesAreLiveUndoableSavedAndCanBeCompared() async throws {
        let store = StudioProjectStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("studio-color-\(UUID().uuidString)"))
        let document = try await openDocument(store: store)
        document.panel = .adjust
        document.prepareTool()
        #expect(await waitUntil { !document.isUpdating && document.liveLooks != nil })
        let item = document.player.currentItem
        document.beginGesture()
        for step in 1...10 { document.setColors("Warmth") { $0.temperature = Double(step) / 10 } }
        document.endGesture()
        document.setColors("Mono filter") { $0.filter = .mono }
        #expect(document.player.currentItem === item)
        #expect(document.historyNames == ["Warmth", "Mono filter"])
        document.setComparing(true)
        #expect(document.isComparing && document.activeLook.colors.filter == .mono)          // the edit itself is untouched
        document.setComparing(false)
        #expect(!document.isCopied)
        document.close()
        let again = try await openDocument(store: store)
        #expect(again.activeLook.colors.temperature == 1 && again.activeLook.colors.filter == .mono)
        again.close()
    }

    @Test func transitionsGoWhereClipsMeetShortenTheVideoAndUndo() async throws {
        let store = StudioProjectStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("studio-tr-\(UUID().uuidString)"))
        let document = try await openDocument(store: store)
        // With one clip, picking a transition splits at the playhead and puts it there, in one step.
        document.seek(toSource: 3)
        document.setTransition(.dissolve)
        #expect(document.timeline.transitions.map(\.at) == [3] && document.historyPosition == 1)
        #expect(document.transitionHardlyShows, "both sides are the same continuous footage")
        document.setTransition(.pushLeft)
        #expect(!document.transitionHardlyShows)
        // It plays the join for the user and stops just after it.
        #expect(await waitUntil { document.isPlaying })
        #expect(await waitUntil(10) { !document.isPlaying })
        #expect(document.editedPlayhead > 3 && document.editedPlayhead < 4.6, "stopped at \(document.editedPlayhead)")
        document.undo(); document.undo()
        #expect(document.timeline.transitions.isEmpty && document.timeline.clips.count == 1)
        // At the very start there is no room to split, so the middle is used.
        document.seek(toSource: 0)
        document.setTransition(.fadeBlack)
        #expect(document.timeline.transitions.map(\.at) == [3])
        document.undo()
        document.seek(toSource: 2); document.split(); document.seek(toSource: 4); document.split()
        document.seek(toSource: 3.9)
        document.setTransition(.dissolve)
        #expect(document.activeJoin == 4)
        #expect(abs(document.editedDuration - 5.5) < 0.01)
        #expect(await waitUntil { !document.isUpdating && abs((document.player.currentItem?.duration.seconds ?? 0) - 5.5) < 0.1 })
        document.setTransitionsEverywhere(.pushLeft)
        #expect(document.timeline.transitions.count == 2)
        document.undo()
        #expect(document.timeline.transitions.count == 1)
        document.setPictureFade(in: 1, out: 0.5)
        document.close()
        let again = try await openDocument(store: store)
        #expect(again.timeline.transitions.map(\.kind) == [.dissolve])
        #expect(again.sequence.fadeIn == 1 && again.sequence.fadeOut == 0.5)
        again.close()
    }
}

@MainActor
struct StudioTextDocumentTests {
    @Test func titlesAreAddedStyledDraggedWithoutRebuildingAndSaved() async throws {
        let store = StudioProjectStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("studio-text-\(UUID().uuidString)"))
        let document = try await openDocument(store: store)
        document.panel = .text
        document.addText(.title)
        let id = try #require(document.selectedLabel)
        #expect(await waitUntil { !document.isUpdating && document.liveLooks != nil })
        let item = document.player.currentItem
        document.beginGesture()
        for step in 1...20 { document.changeLabel(id, "Move") { $0.x = 0.2 + Double(step) * 0.01 } }
        document.endGesture()
        document.changeStyle(id) { $0.color = .yellow }
        #expect(document.player.currentItem === item, "rebuilt while dragging text")
        #expect(document.historyNames == ["Add title", "Move", "Text style"])
        document.close()
        let again = try await openDocument(store: store)
        #expect(again.annotations.first?.style?.color == .yellow && abs((again.annotations.first?.x ?? 0) - 0.4) < 0.001)
        again.close()
    }

    @Test func captionsCanBeDividedJoinedRetimedAndStyled() async throws {
        let store = StudioProjectStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("studio-cap-\(UUID().uuidString)"))
        let document = try await openDocument(store: store)
        let file = store.directory.appendingPathComponent("in.vtt")
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        try "WEBVTT\n\n00:01.000 --> 00:05.000\none two three four\n".write(to: file, atomically: true, encoding: .utf8)
        document.importSRT(from: file)
        #expect(document.captions.count == 1)
        document.seek(toSource: 3)
        document.splitCaption()
        #expect(document.captions.map(\.text) == ["one two", "three four"])
        document.seek(toSource: 2)
        document.joinCaption()
        #expect(document.captions.map(\.text) == ["one two three four"])
        document.setSpan(TimeSpan(2, 4), ofText: document.captions[0].id)
        document.setCaptionLook { $0.place = .top }
        #expect(document.captions[0].span == TimeSpan(2, 4))
        #expect(document.shownLabels.first?.y == 0.1)
        document.undo()
        #expect(document.captionLook.place == .bottom)
        document.close()
    }

    @Test func aPictureOnTopStaysForTheWholeVideoAndTextFollowsItsClip() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("studio-logo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let logo = folder.appendingPathComponent("logo.png")
        let c = CGContext(data: nil, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        try NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: logo)
        let document = try await openDocument()
        document.addPictureOverlay(logo)
        #expect(document.annotations.first?.span == TimeSpan(0, document.timeline.sourceDuration))
        #expect(!document.isCopied)
        document.addPictureOverlay(folder.appendingPathComponent("nothing.png"))
        #expect(document.annotations.count == 1)
        document.seek(toSource: 1); document.addText(.label)
        document.seek(toSource: 3); document.split()
        document.movePiece(document.timeline.clips[1], to: 0)
        // The label ran across the split, so it is now in two parts, each with its own footage.
        let parts = document.annotations.filter { $0.kind == .text }.map(\.span).sorted { $0.start < $1.start }
        #expect(parts.count == 2 && parts.last!.start >= 3.9)
        document.close()
    }
}

@MainActor
struct StudioCutoutDocumentTests {
    @Test func removingTheBackgroundIsUndoableSavedAndSwitchesToMOVForTransparency() async throws {
        let store = StudioProjectStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("studio-cut-\(UUID().uuidString)"))
        let document = try await openDocument(store: store)
        document.panel = .cutout
        document.setCutout("Remove background") { $0 = Cutout() }
        #expect(document.activeCutout != nil && !document.isCopied)
        document.setCutout("Transparent background") { $0?.behind = .transparent }
        #expect(document.exportFormat == .mov)
        document.undo(); document.undo()
        #expect(document.activeCutout == nil && document.isCopied)
        document.redo()
        document.close()
        let again = try await openDocument(store: store)
        #expect(again.activeCutout?.behind == .color)
        again.close()
    }

    @Test(.enabled(if: Cutout.anythingIsAvailable)) func anySubjectMakesItsMaskOnceAndRemembersIt() async throws {
        let store = StudioProjectStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("studio-mask-\(UUID().uuidString)"))
        let document = try await openDocument(store: store)
        document.setCutout("Remove background") { $0 = Cutout(); $0?.subject = .anything }
        #expect(document.maskProgress != nil)
        #expect(await waitUntil(240) { document.maskProgress == nil })
        #expect(document.maskMessage == nil, "\(document.maskMessage ?? "")")
        #expect(document.readyMasks.count == 1)
        #expect(await waitUntil { !document.isUpdating })
        document.close()
        let again = try await openDocument(store: store)
        #expect(again.readyMasks.count == 1 && again.maskProgress == nil)
        again.close()
    }

    @Test(.enabled(if: Cutout.anythingIsAvailable && FileManager.default.fileExists(atPath: "/Library/User Pictures/Animals/Parrot.heic")))
    func aPictureClipGetsItsOwnMaskToo() async throws {
        let document = try await openDocument(store: StudioProjectStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("studio-pmask-\(UUID().uuidString)")))
        let parrot = URL(fileURLWithPath: "/Library/User Pictures/Animals/Parrot.heic")
        document.add([parrot])
        #expect(await waitUntil { document.sequence.clips.count == 2 })
        document.seek(toSource: document.sequence.offsets[1] + 1)
        document.selectedClip = document.timeline.clips[1]
        document.setCutout("Remove background") { $0 = Cutout(); $0?.subject = .anything }
        #expect(await waitUntil(240) { document.maskProgress == nil && document.readyMasks[parrot.path] != nil })
        #expect(await waitUntil { !document.isUpdating })
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("parrot-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: out) }
        document.export(to: out)
        #expect(await waitUntil { if case .done = document.exportState { true } else { false } })
        document.close()
    }

    @Test(.enabled(if: Cutout.anythingIsAvailable)) func choosingPeopleAgainStopsThePass() async throws {
        let document = try await openDocument()
        document.setCutout("Remove background") { $0 = Cutout(); $0?.subject = .anything }
        document.setCutout("Keep people") { $0?.subject = .people }
        #expect(document.maskProgress == nil && document.maskTask == nil)
        document.close()
    }
}

@MainActor
struct StudioEraseDocumentTests {
    @Test func boxesAreDrawnMovedLiveUndoneAndSaved() async throws {
        let store = StudioProjectStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("studio-erase-\(UUID().uuidString)"))
        let document = try await openDocument(store: store)
        document.panel = .erase
        document.beginErasing()
        #expect(await waitUntil { !document.isUpdating && document.liveLooks != nil })
        document.addErase(CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.1))
        let id = try #require(document.selectedErase)
        #expect(!document.isCopied)
        #expect(await waitUntil { !document.isUpdating })
        let item = document.player.currentItem
        document.beginGesture()
        for step in 1...10 { document.placeErase(id, CGRect(x: 0.1 + Double(step) * 0.02, y: 0.1, width: 0.2, height: 0.1)) }
        document.endGesture()
        #expect(document.player.currentItem === item, "rebuilt while dragging a box")
        #expect(document.historyNames == ["Erase area", "Move box"])
        document.endErasing()
        document.undo()
        #expect(abs(document.erases[0].keys[0].rect.minX - 0.1) < 1e-9)
        document.close()
        let again = try await openDocument(store: store)
        #expect(again.erases.count == 1)
        again.removeErase(again.erases[0].id)
        #expect(again.isCopied)
        again.close()
    }

    @Test func followingAndOtherMomentsRunInTheBackgroundAndCanBeStopped() async throws {
        let document = try await openDocument(store: StudioProjectStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("studio-follow-\(UUID().uuidString)")))
        document.addErase(CGRect(x: 0.4, y: 0.4, width: 0.15, height: 0.15))
        let id = try #require(document.selectedErase)
        document.follow(id)
        #expect(document.eraseProgress != nil)
        #expect(await waitUntil(120) { document.eraseProgress == nil })
        document.changeErase(id, "Box timing") { $0.span = TimeSpan(1, 2) }
        document.setEraseMethod(.background, of: id)
        #expect(await waitUntil(120) { document.eraseProgress == nil })
        #expect(document.readyPlates[id] != nil, "\(document.eraseMessage ?? "no plate")")
        document.follow(id)
        document.cancelErasePass()
        #expect(document.eraseProgress == nil)
        document.close()
    }
}

@MainActor
struct StudioExportDocumentTests {
    @Test func aDestinationSetsTheChoicesAndNeverEnlarges() async throws {
        let document = try await openDocument()
        document.choose(ExportPreset.all.first { $0.name == "Small file" }!)
        #expect(document.exportFormat == .mp4 && document.exportQuality == .smaller)
        #expect(document.exportScale == .original, "a 540p video must not be blown up to 720p")
        document.choose(ExportPreset.all.first { $0.name == "GIF" }!)
        #expect(document.exportFormat == .gif)
        let reels = ExportPreset.all.first { $0.name == "Reels / TikTok" }!
        document.choose(reels)
        #expect(!document.matchesShape(reels.shape!))
        document.setCanvas(reels.shape)
        #expect(document.matchesShape(reels.shape!))
        document.close()
    }

    @Test func replacingTheOriginalKeepsTheOldFileAsideAndForgetsTheEdits() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("studio-replace-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let original = folder.appendingPathComponent("talk.mp4"), aside = folder.appendingPathComponent("aside.mp4")
        try FileManager.default.copyItem(at: try await Footage.shared.clip(), to: original)
        let store = StudioProjectStore(directory: folder.appendingPathComponent("store"))
        let document = StudioDocument(store: store)
        document.load(url: original)
        #expect(await waitUntil { document.isLoaded })
        #expect(!document.canReplaceOriginal, "nothing to replace it with yet")
        document.setTrim(start: 2)
        #expect(document.canReplaceOriginal)
        document.replaceOriginal(moveAside: { try FileManager.default.moveItem(at: $0, to: aside) })
        #expect(await waitUntil { document.isLoaded && !document.hasEdits && abs(document.editedDuration - 4) < 0.2 })
        #expect(FileManager.default.fileExists(atPath: aside.path))
        #expect(abs(try await AVURLAsset(url: aside).load(.duration).seconds - 6) < 0.2)
        #expect(store.project(for: original, duration: document.timeline.sourceDuration) == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix(".") }.isEmpty)
        document.close()
    }

    @Test func theSampleAndPictureCannotBeReplaced() async throws {
        let document = StudioDocument()
        document.loadDemo()
        #expect(await waitUntil(120) { document.isLoaded })
        document.setTrim(start: 1)
        #expect(!document.canReplaceOriginal)
        document.close()
    }
}
