import AppKit
import StudioEngine

/// The menu bar while a Studio window is in front. Every editing action is here; single-letter keys are named in the titles rather than
/// bound, so that typing in a text box never triggers one.
@MainActor
enum StudioMenu {
    static func build(for controller: StudioWindowController) -> NSMenu {
        let main = NSMenu()
        func submenu(_ title: String) -> NSMenu {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title)
            item.submenu = menu
            main.addItem(item)
            return menu
        }
        func add(_ title: String, to menu: NSMenu, key: String = "", modifiers: NSEvent.ModifierFlags = [.command], _ run: @escaping @MainActor (StudioDocument) -> Void) {
            let item = StudioMenuItem(title: title, action: #selector(StudioWindowController.runMenuItem(_:)), keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            item.target = controller
            item.run = run
            menu.addItem(item)
        }
        /// Text boxes handle these themselves; otherwise the window does.
        func standard(_ title: String, to menu: NSMenu, _ selector: String, key: String, modifiers: NSEvent.ModifierFlags = [.command]) {
            let item = NSMenuItem(title: title, action: Selector((selector)), keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            menu.addItem(item)
        }

        let app = submenu("CaptureDeck")
        standard("Hide CaptureDeck", to: app, "hide:", key: "h")
        app.addItem(.separator())
        standard("Quit CaptureDeck", to: app, "terminate:", key: "q")

        let file = submenu("File")
        add("Open Video…", to: file, key: "o") { [weak controller] _ in controller?.openFile() }
        add("Add Media…", to: file, key: "i") { if $0.isLoaded { StudioMedia.choose(for: $0) } }
        add("Export…", to: file, key: "e") { [weak controller] _ in controller?.export() }
        file.addItem(.separator())
        standard("Close Window", to: file, "performClose:", key: "w")

        let edit = submenu("Edit")
        standard("Undo", to: edit, "undo:", key: "z")
        standard("Redo", to: edit, "redo:", key: "z", modifiers: [.command, .shift])
        add("History", to: edit, key: "y") { $0.panel = .history }
        edit.addItem(.separator())
        standard("Cut", to: edit, "cut:", key: "x")
        standard("Copy", to: edit, "copy:", key: "c")
        standard("Paste", to: edit, "paste:", key: "v")
        standard("Select All", to: edit, "selectAll:", key: "a")

        let clip = submenu("Clip")
        add("Split at Playhead  (S)", to: clip) { $0.split() }
        add("Delete  (⌫)", to: clip) { $0.deleteSelection() }
        add("Start Video Here  (I)", to: clip) { $0.setTrim(start: $0.playhead) }
        add("End Video Here  (O)", to: clip) { $0.setTrim(end: $0.playhead) }
        add("Hold This Picture  (F)", to: clip) { $0.addFreeze() }
        clip.addItem(.separator())
        add("Move Earlier  (⌥←)", to: clip) { $0.moveActivePiece(by: -1) }
        add("Move Later  (⌥→)", to: clip) { $0.moveActivePiece(by: 1) }
        add("Mute or Unmute  (M)", to: clip) { $0.toggleClipMute() }
        clip.addItem(.separator())
        for speed in [0.25, 0.5, 1, 2, 4] { add(String(format: "Speed %g×", speed), to: clip) { $0.setSpeed(speed) } }
        clip.addItem(.separator())
        add("Rotate Left", to: clip) { $0.rotate(clockwise: false) }
        add("Rotate Right", to: clip) { $0.rotate(clockwise: true) }
        add("Flip Left to Right", to: clip) { $0.flip(horizontal: true) }
        add("Flip Top to Bottom", to: clip) { $0.flip(horizontal: false) }

        let insert = submenu("Insert")
        for preset in TextPreset.allCases { add(preset.title, to: insert) { $0.addText(preset) } }
        add("Box", to: insert) { $0.addAnnotation(.box) }
        add("Zoom", to: insert) { $0.addZoomAtPlayhead() }

        let view = submenu("Tools")
        for tool in StudioInspector.Tab.allCases { add(tool.rawValue, to: view) { $0.panel = tool } }
        return main
    }
}

final class StudioMenuItem: NSMenuItem {
    var run: (@MainActor (StudioDocument) -> Void)?
}
