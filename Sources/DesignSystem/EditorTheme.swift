import AppKit
import SwiftUI

/// The editor's own colours: solid panels in a calm blue-grey, one teal accent, and a dotted canvas. Each token resolves to its
/// dark or light value from the effective appearance, so the editor follows the system setting.
public enum EditorTheme {
    /// Behind everything (window, margins).
    public static let background = token(dark: 0x111418, light: 0xE9EDF1)
    /// The title bar, the tool ribbon and floating controls.
    public static let panel = token(dark: 0x1A1E23, light: 0xFFFFFF)
    /// The options bar under the ribbon, and fields on a panel.
    public static let panelRaised = token(dark: 0x21262C, light: 0xF3F6F9)
    public static let border = token(dark: 0x2C333B, light: 0xD9E0E7)
    public static let text = token(dark: 0xEAEEF2, light: 0x14202A)
    /// Secondary text and idle icons. At least 4.5:1 on every panel in both modes.
    public static let muted = token(dark: 0x9AA5B1, light: 0x566573)
    /// Hover wash on buttons and chips.
    public static let chip = token(dark: 0x272D35, light: 0xE8EDF2)

    /// The accent for fills and rings.
    public static let accent = NSColor(hex: 0x1D87A9)
    /// The accent as text or an icon (lighter in dark mode, deeper in light mode, so it stays readable).
    public static let accentText = token(dark: 0x6CC6E3, light: 0x0F6683)
    /// The wash behind the selected tool.
    public static let selection = NSColor(name: nil) { appearance in
        NSColor(hex: 0x1D87A9).withAlphaComponent(appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? 0.26 : 0.14)
    }
    /// A filled primary button (white text on it passes 4.5:1).
    public static let primary = NSColor(hex: 0x16708D)

    /// The pasteboard around the picture, and the dots on it.
    public static let canvas = token(dark: 0x0D1013, light: 0xDDE3E9)
    public static let canvasDot = token(dark: 0x242A32, light: 0xC6CFD8)

    private static func token(dark: UInt32, light: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            NSColor(hex: appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light)
        }
    }
}

/// The dotted pasteboard behind the picture. One small tile is drawn once per appearance and repeated by the system, so
/// redrawing the whole window (a resize, say) costs a single pattern fill.
public final class DotGridView: NSView {
    public override var isOpaque: Bool { true }
    private static let spacing: CGFloat = 22
    private var tileColor: NSColor?
    private var tileIsDark: Bool?

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        tileColor = nil
        needsDisplay = true
    }

    private func tile() -> NSColor {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if let tileColor, tileIsDark == dark { return tileColor }
        let size = NSSize(width: Self.spacing, height: Self.spacing)
        let image = NSImage(size: size, flipped: false) { rect in
            self.effectiveAppearance.performAsCurrentDrawingAppearance {
                EditorTheme.canvas.setFill()
                rect.fill()
                EditorTheme.canvasDot.setFill()
                NSBezierPath(ovalIn: NSRect(x: rect.midX - 0.9, y: rect.midY - 0.9, width: 1.8, height: 1.8)).fill()
            }
            return true
        }
        let color = NSColor(patternImage: image)
        tileColor = color
        tileIsDark = dark
        return color
    }

    public override func draw(_ dirtyRect: NSRect) {
        let area = dirtyRect.intersection(bounds)           // a redraw of "everything" arrives as an infinite rectangle
        guard !area.isNull, !area.isEmpty else { return }
        tile().setFill()
        area.fill()
    }
}

public extension Color {
    /// SwiftUI access to the editor's colours, e.g. `Color(editor: EditorTheme.panel)`.
    init(editor token: NSColor) { self.init(nsColor: token) }
}
