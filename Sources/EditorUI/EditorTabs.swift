import EditorEngine
import Foundation

/// The ribbon's four tabs. Which tab holds which tool is decided here, in one place.
public enum EditorTab: String, CaseIterable, Identifiable, Sendable {
    case annotate, redact, image, beautify

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .annotate: "Annotate"
        case .redact: "Redact"
        case .image: "Image"
        case .beautify: "Beautify"
        }
    }

    /// What to do next, shown in the options bar while Select is the tool and nothing is selected.
    var guidance: String {
        switch self {
        case .annotate: "Pick a tool above to draw, or click an object to edit it"
        case .redact: "Pick how to hide private details: Redact, Blur, Pixelate, Hide Text or Auto"
        case .image: "Crop, rotate, resize, adjust colors or remove the background"
        case .beautify: "Pick a look above, then fine-tune it on the right"
        }
    }
}

/// A ribbon button that does something once (rotate, crop, resize) instead of choosing a tool.
public struct RibbonAction: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let tooltip: String
    /// The selector sent down the responder chain to the editor window.
    public let selector: String
    /// Said by the toast after it ran.
    public let confirmation: String
}

public enum RibbonItem: Identifiable, Equatable, Sendable {
    case tool(EditorToolDescriptor)
    case action(RibbonAction)

    public var id: String {
        switch self {
        case .tool(let tool): tool.id
        case .action(let action): action.id
        }
    }
}

extension EditorToolRegistry {
    /// Always at the left of the ribbon, whatever tab is open: choosing and selecting.
    public static let pinned: [EditorToolDescriptor] = [pointer, rectangleSelect, freehandSelect]

    private static func action(_ id: String, _ title: String, _ tooltip: String, _ selector: String, _ done: String) -> RibbonItem {
        .action(RibbonAction(id: id, title: title, tooltip: tooltip, selector: selector, confirmation: done))
    }

    /// The groups of each tab, left to right.
    public static func ribbon(for tab: EditorTab) -> [[RibbonItem]] {
        switch tab {
        case .annotate:
            return [
                [.tool(rectangle), .tool(roundedRectangle), .tool(ellipse)],
                [.tool(line), .tool(arrow), .tool(curvedArrow), .tool(doubleArrow), .tool(measure)],
                [.tool(pencil), .tool(highlighter), .tool(smartMarker), .tool(fill)],
                [.tool(text), .tool(callout), .tool(ovalCallout), .tool(step), .tool(stepLetter), .tool(stamp)],
                [.tool(spotlight), .tool(magnifier)],
            ]
        case .redact:
            return [[.tool(redactBrush), .tool(blur), .tool(pixelate), .tool(erase), .tool(hideText), .tool(autoRedact)]]
        case .image:
            return [
                [action("crop", "Crop", "Crop to Selection", "cropToSelection:", "Cropped to the selection"),
                 action("rotateLeft", "Rotate L", "Rotate Left", "rotateLeft:", "Rotated left"),
                 action("rotateRight", "Rotate R", "Rotate Right", "rotateRight:", "Rotated right"),
                 action("flipHorizontal", "Flip H", "Flip Horizontal", "flipHorizontal:", "Flipped horizontally"),
                 action("flipVertical", "Flip V", "Flip Vertical", "flipVertical:", "Flipped vertically"),
                 action("rotateAngle", "Angle", "Rotate by Angle…", "rotateImageByAngle:", "")],
                [action("resize", "Resize", "Resize Image…", "resizeImage:", ""),
                 action("canvasSize", "Canvas", "Canvas Size…", "canvasSize:", "")],
                [.tool(adjust), .tool(removeBackground)],
                [.tool(extractText), .tool(pickColor)],
            ]
        case .beautify:
            return []
        }
    }

    /// The tab a tool lives in (pinned tools are in every tab, so they have none).
    public static func tab(containing toolID: String) -> EditorTab? {
        EditorTab.allCases.first { tab in ribbon(for: tab).joined().contains { $0.id == toolID } }
    }

    /// The tools that are new in this version get a small dot until they are used.
    static let newToolIDs: Set<String> = [curvedArrow.id, erase.id, stamp.id, measure.id, autoRedact.id, adjust.id, removeBackground.id]

    /// The widest a tab's ribbon gets, in buttons and gaps, so the window can open wide enough for any of them.
    static var widestRibbonItems: (buttons: Int, groups: Int) {
        EditorTab.allCases.map { tab in
            let groups = ribbon(for: tab)
            return (pinned.count + groups.reduce(0) { $0 + $1.count }, groups.count + 1)
        }.max { $0.0 < $1.0 } ?? (pinned.count, 1)
    }
}
