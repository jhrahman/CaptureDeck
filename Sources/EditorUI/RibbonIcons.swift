import CoreGraphics
import EditorEngine
import SwiftUI

/// The ribbon's drawings: the 24 × 24 line icons of the design, drawn as vectors so they stay sharp at any size and take the
/// tint of the button.
enum RibbonIcons {
    static let paths: [String: String] = [
        "pointer": "M6 3l12 7-5.2 1.6L11 17z",
        "selectRect": "M4 4h16v16H4z",
        "selectFreehand": "M12 4c4.4 0 8 2 8 4.5S16.4 13 12 13 4 11 4 8.5 7.6 4 12 4zM9 13c-1 2-1 4 1 5s3-1 3-2",
        "rectangle": "M4 6h16v12H4z",
        "roundedRectangle": "M8 6h8a4 4 0 014 4v4a4 4 0 01-4 4H8a4 4 0 01-4-4v-4a4 4 0 014-4z",
        "ellipse": "M12 5c4.4 0 8 3.1 8 7s-3.6 7-8 7-8-3.1-8-7 3.6-7 8-7z",
        "line": "M5 19L19 5",
        "arrow": "M5 19L19 5M9 5h10v10",
        "curvedArrow": "M4 19c1-8 6-12 15-12M14 3l5 4-4 5",
        "doubleArrow": "M4 12h16M8 8l-4 4 4 4M16 8l4 4-4 4",
        "measure": "M3 16L16 3l5 5L8 21zM7.5 11.5l2 2M10.5 8.5l2 2M13.5 5.5l2 2",
        "pencil": "M4 20l1-4L16 5l3 3L8 19zM14 7l3 3",
        "highlighter": "M4 20h8M14 4l6 6-8 8H8l-3-3v-3z",
        "smartMarker": "M4 20h8M14 4l6 6-8 8H8l-3-3v-3zM4 15h3M4 12h2",
        "fill": "M5 12l7-7 7 7-6 6a2 2 0 01-3 0zM20 16c1 1.5 1 3-.5 3S18 17.5 20 16z",
        "text": "M5 7V5h14v2M12 5v14M9 19h6",
        "callout": "M4 5h16v11h-8l-4 4v-4H4z",
        "ovalCallout": "M12 4c4.4 0 8 2.7 8 6s-3.6 6-8 6l-4 4v-4.5C5.5 14.8 4 12.6 4 10c0-3.3 3.6-6 8-6z",
        "step": "M12 4a8 8 0 100 16 8 8 0 000-16zM10.5 9.5L12.5 8v8",
        "stepLetter": "M12 4a8 8 0 100 16 8 8 0 000-16zM9 16l3-8 3 8M10 13.5h4",
        "stamp": "M9 4h6v5l3 3v2H6v-2l3-3zM5 18h14v2H5z",
        "spotlight": "M12 9a3 3 0 100 6 3 3 0 000-6zM12 3v2M12 19v2M3 12h2M19 12h2M5.6 5.6L7 7M17 17l1.4 1.4M18.4 5.6L17 7M7 17l-1.4 1.4",
        "magnifier": "M11 4a7 7 0 100 14 7 7 0 000-14zM16 16l4 4M11 8v6M8 11h6",
        "redactBrush": "M5 19c3 0 4-1 4-3a3 3 0 013-3M12 13.5L19.5 5 19 4.5 10.5 12",
        "blur": "M12 4c4 4.7 6 7.7 6 10.5a6 6 0 01-12 0C6 11.7 8 8.7 12 4z",
        "pixelate": "M4 4h5v5H4zM15 4h5v5h-5zM9.5 9.5h5v5h-5zM4 15h5v5H4zM15 15h5v5h-5z",
        "erase": "M14.5 4.5l5 5-9.5 9.5H6.5l-3-3zM8.5 10.5l5 5M11 19h9",
        "hideText": "M4 8V5a1 1 0 011-1h3M16 4h3a1 1 0 011 1v3M20 16v3a1 1 0 01-1 1h-3M8 20H5a1 1 0 01-1-1v-3M8 9h8M12 9v7",
        "autoRedact": "M4 8V5a1 1 0 011-1h3M16 4h3a1 1 0 011 1v3M20 16v3a1 1 0 01-1 1h-3M8 20H5a1 1 0 01-1-1v-3M12 8l1 3 3 1-3 1-1 3-1-3-3-1 3-1z",
        "crop": "M7 3v14h14M3 7h14v14",
        "rotateLeft": "M4 12a8 8 0 118 8M4 5v5h5",
        "rotateRight": "M20 12a8 8 0 10-8 8M20 5v5h-5",
        "flipHorizontal": "M12 3v18M8 7L3 17h5zM16 7l5 10h-5z",
        "flipVertical": "M3 12h18M7 8L17 3v5zM7 16l10 5v-5z",
        "rotateAngle": "M5 19h14M5 19L15 9M9 19a4 4 0 00-1-3",
        "resize": "M4 14v6h6M20 10V4h-6M4 20l7-7M20 4l-7 7",
        "canvasSize": "M4 4h16v16H4zM8 8h8v8H8z",
        "adjust": "M4 7h10M18 7h2M4 17h2M10 17h10M14 5v4M8 15v4",
        "removeBackground": "M12 5a3 3 0 100 6 3 3 0 000-6zM6 19c0-3 2.5-5 6-5s6 2 6 5",
        "extractText": "M5 4h14v16H5zM8 9h8M8 13h8M8 17h5",
        "pickColor": "M15 4l5 5-3 1-7.5 7.5H6.5V14L14 6.5zM14 6l4 4",
        // Used by the title bar and the panels.
        "undo": "M9 6L4 11l5 5M4 11h9a4 4 0 010 8h-3",
        "redo": "M15 6l5 5-5 5M20 11h-9a4 4 0 000 8h3",
        "library": "M4 5h16v14H4zM9 5v14",
        "copy": "M8 8h11v12H8zM5 16V4h11",
        "pin": "M9 4h6l-1 6 3 3v2H7v-2l3-3zM12 15v5",
        "share": "M12 15V4M8 8l4-4 4 4M5 13v7h14v-7",
        "save": "M12 4v11M7 11l5 5 5-5M5 20h14",
        "chevron": "M7 10l5 5 5-5",
        "check": "M5 12l4 4 10-10",
        "plus": "M12 5v14M5 12h14",
        "minus": "M5 12h14",
        "drag": "M12 4v10M8 10l4 4 4-4M5 20h14",
    ]

    /// Tools whose outline is dashed, as the selection tools are.
    static let dashed: Set<String> = ["selectRect", "selectFreehand"]

    private static let cache = PathCache()
    private final class PathCache: @unchecked Sendable {
        private let lock = NSLock()
        private var paths: [String: CGPath] = [:]
        func path(_ id: String, make: () -> CGPath) -> CGPath {
            lock.lock(); defer { lock.unlock() }
            if let hit = paths[id] { return hit }
            let made = make()
            paths[id] = made
            return made
        }
    }

    static func path(_ id: String) -> CGPath { cache.path(id) { SVGPathParser.path(paths[id] ?? "") } }
}

/// One ribbon icon, scaled from its 24-point grid to whatever size it is given.
struct RibbonIcon: View {
    let id: String
    var size: CGFloat = 22

    var body: some View {
        Canvas { context, canvasSize in
            let scale = min(canvasSize.width, canvasSize.height) / 24
            var transform = CGAffineTransform(scaleX: scale, y: scale)
            guard let path = RibbonIcons.path(id).copy(using: &transform) else { return }
            let style = StrokeStyle(lineWidth: 1.8 * scale, lineCap: .round, lineJoin: .round,
                                    dash: RibbonIcons.dashed.contains(id) ? [3 * scale, 3 * scale] : [])
            context.stroke(Path(path), with: .foreground, style: style)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
