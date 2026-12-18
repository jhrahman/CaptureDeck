import AppKit
import Foundation
import Testing
@testable import StudioUI

@MainActor
struct StudioControllerTests {
    @Test func pastingAnythingButAVideoFileOpensNothing() throws {
        let board = NSPasteboard(name: NSPasteboard.Name("capturedeck.test.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        #expect(!StudioController.shared.showFromPasteboard(board))               // empty
        board.clearContents()
        board.setString("some text", forType: .string)
        #expect(!StudioController.shared.showFromPasteboard(board))               // text
        let note = FileManager.default.temporaryDirectory.appendingPathComponent("note-\(UUID().uuidString).txt")
        try Data("x".utf8).write(to: note)
        defer { try? FileManager.default.removeItem(at: note) }
        board.clearContents()
        board.writeObjects([note as NSURL])
        #expect(!StudioController.shared.showFromPasteboard(board))               // a file that is not a video
        #expect(!StudioController.shared.hasOpenWindows)
    }

    @Test func onlyVideoFilesAreOpened() {
        for name in ["a.mov", "a.MP4", "a.m4v"] { #expect(StudioController.canOpen(URL(fileURLWithPath: "/tmp/\(name)"))) }
        for name in ["a.png", "a.deck", "a.gif", "a"] { #expect(!StudioController.canOpen(URL(fileURLWithPath: "/tmp/\(name)"))) }
    }
}

@MainActor
struct StudioMenuTests {
    @Test func everyToolAndEditingActionIsInTheMenuBar() throws {
        let controller = StudioWindowController(onClosed: { _ in })
        let menu = StudioMenu.build(for: controller)
        let titles = menu.items.flatMap { $0.submenu?.items.map(\.title) ?? [] }
        for wanted in ["Open Video…", "Add Media…", "Export…", "Undo", "Redo", "History", "Split at Playhead  (S)", "Rotate Right", "Title", "Speed 0.5×"] {
            #expect(titles.contains(wanted), "\(wanted)")
        }
        for tool in StudioInspector.Tab.allCases { #expect(titles.contains(tool.rawValue)) }
        // No bare letter is bound, so typing in a text box stays typing.
        for item in menu.items.flatMap({ $0.submenu?.items ?? [] }) where !item.keyEquivalent.isEmpty {
            #expect(item.keyEquivalentModifierMask.contains(.command), "\(item.title)")
        }
        let speed = try #require(menu.items.flatMap { $0.submenu?.items ?? [] }.first { $0.title == "History" })
        controller.runMenuItem(speed)
        #expect(controller.document.panel == .history)
    }
}
