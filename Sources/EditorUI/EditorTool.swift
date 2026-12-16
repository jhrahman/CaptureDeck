import AppKit
import CoreModels
import EditorEngine
import Settings

/// What a tool needs to know about the editor while handling an event.
struct ToolContext {
    let document: EditorDocument
    /// Device pixels per image pixel (the zoom). Used to keep handles a constant size on screen.
    let zoom: CGFloat
    /// The look new shapes get from the active tool (from Settings, or the properties bar).
    let style: AnnotationStyle
    /// Lets a tool ask the editor for things only the editor can do (like opening the text editor).
    var host: (any ToolHost)?
    /// 1 for a single click, 2 for a double-click.
    var clickCount = 1
    /// Rectangle select: crop the picture the moment a dragged edge or corner is released (no Crop button needed).
    var cropOnSelectionDrag = false
    /// Rectangle select: keep the whole picture selected, so every edge can be dragged (also again after a crop).
    var keepWholeImageSelected = false
    /// Extract Text: how to read, and whether copied text keeps the picture's line breaks.
    var textOptions = TextReadingOptions()
    var keepsLineBreaks = true
    /// Double-click a line or arrow to add a point and bend it.
    var curvedLines = true

    /// A distance measured in screen points, expressed in image pixels.
    func imagePixels(forScreenPoints points: CGFloat) -> CGFloat { points / max(zoom, 0.0001) * (NSScreen.main?.backingScaleFactor ?? 2) }
}

/// What the inline text editor is editing.
enum TextEditKind {
    case plain
    /// A speech bubble. `tip` is where its tail points; nil lets the editor choose a default below the box.
    case callout(oval: Bool, tip: CGPoint?)
}

@MainActor
protocol ToolHost: AnyObject {
    /// Opens the inline text editor over `rect` (image pixels). `annotationID` is set when editing existing text.
    func editText(annotationID: UUID?, rect: CGRect, text: String, style: AnnotationStyle, kind: TextEditKind)
    /// What the Stamp tool places (chosen in the inspector).
    var currentStamp: StampContent { get }
    /// The Measure tool finished a calibration stroke: `pixels` long on the picture. The host asks what that length really is.
    func calibrationMeasured(pixels: Double)
    /// The Eyedropper picked this colour (the editor shows it, with its values, in the properties bar).
    func pickedColor(_ color: RGBAColor)
    /// Extract Text read this from the picture because the user asked to copy it.
    func recognizedText(_ text: String)
}

extension ToolHost {
    func recognizedText(_ text: String) {}
    var currentStamp: StampContent { .symbol("check") }
    func calibrationMeasured(pixels: Double) {}
}

/// A tool the user can pick. Tools are added by registering them in `EditorToolRegistry`; the toolbar, the Tools menu,
/// the single-key shortcuts, the properties bar, the default-tool setting and each tool's style settings are all
/// generated from that list.
@MainActor
protocol EditorTool: AnyObject {
    var descriptor: EditorToolDescriptor { get }
    /// Shapes being drawn right now (shown until the mouse is released).
    var previewAnnotations: [Annotation] { get }
    /// Points are in image pixels, origin top-left.
    func cursor(at point: CGPoint, context: ToolContext) -> NSCursor
    func mouseDown(at point: CGPoint, context: ToolContext)
    func mouseDragged(to point: CGPoint, context: ToolContext)
    func mouseUp(at point: CGPoint, context: ToolContext)
    /// Return true if the key was used.
    func keyDown(_ event: NSEvent, context: ToolContext) -> Bool
    /// Called when another tool is chosen.
    func deactivate()
}

extension EditorTool {
    var previewAnnotations: [Annotation] { [] }
}

/// A tool that also draws on top of the picture and reacts to the pointer before any button is pressed (Hide Text highlights the
/// words it found). Points are in image pixels.
@MainActor
protocol OverlayTool: EditorTool {
    func drawOverlay(in context: CGContext, unit: CGFloat)
    /// The pointer moved with no button down. Returns true if the overlay must be redrawn.
    func pointerMoved(to point: CGPoint, context: ToolContext) -> Bool
    /// Set by the canvas: the tool calls it when its overlay or status changes by itself (text detection finished).
    var overlayChanged: (() -> Void)? { get set }
    /// A line for the options bar ("Reading text…", "23 words found").
    var statusText: String { get }
    /// An extra button for the options bar, if the tool has one.
    var barButton: (title: String, symbol: String)? { get }
    func pressBarButton(context: ToolContext)
    /// The part of the picture the overlay currently covers, so only that is redrawn when the pointer moves. Nil = all of it.
    var overlayRect: CGRect? { get }
    /// The tool was chosen (or the picture changed): get ready, for example start reading the text.
    func prepare(context: ToolContext)
}

extension OverlayTool {
    var statusText: String { "" }
    var barButton: (title: String, symbol: String)? { nil }
    func pressBarButton(context: ToolContext) {}
    func prepare(context: ToolContext) {}
    var overlayRect: CGRect? { nil }
}

/// A look setting the properties bar can show for a tool.
public enum StyleProperty: String, Sendable, CaseIterable {
    case stroke, fill, width
    /// The two ends of a line: arrowheads and so on. (Declared here so they sit next to Width in the bar.)
    case startHead, endHead
    case opacity, dash, cornerRadius
    /// Hand-drawn look for lines and arrows, and a contrasting band around lines and shapes.
    case sketchy, halo
    case fontName, fontSize, bold, italic, alignment
    /// Blur radius, pixel block size, or magnifier zoom.
    case strength
    /// Magnifier zoom (stored as the style's strength).
    case zoom
    /// Text color inside bubbles.
    case textColor
    /// How a redaction hides things: blur, pixelate or a solid cover.
    case redaction
    /// Extra text looks.
    case underline, strikethrough, textOutline, textShadow, lineSpacing, letterSpacing
}

/// The panel that opens on the right of the picture for a tool that needs more room than the options bar.
public enum InspectorPanel: String, Sendable, Equatable {
    case adjust, beautify, autoRedact, stamps, removeBackground
}

public struct EditorToolDescriptor: Sendable, Identifiable, Equatable {
    public enum Kind: Sendable { case pixelSelection, object, draw }

    public let id: String
    public let title: String
    public let symbol: String
    /// Single key that switches to this tool while the canvas has focus.
    public let key: String
    public let kind: Kind
    /// Which look settings this tool has (shown in the properties bar and in Settings).
    public let styleProperties: [StyleProperty]
    /// What new shapes look like until the user changes it.
    public let defaultStyle: AnnotationStyle
    /// Names for properties where "Color" / "Fill" would be unclear (a step's circle and number, a text's background).
    public let propertyTitles: [StyleProperty: String]
    /// Color of the tool's icon in the toolbar and menus, so tools are easy to tell apart at a glance.
    public let iconColor: RGBAColor
    /// One line on what the tool does, shown beside its name in the options bar.
    public let hint: String
    /// The right-hand panel this tool opens, if any.
    public let inspector: InspectorPanel?

    init(id: String, title: String, symbol: String, key: String, kind: Kind = .pixelSelection,
         styleProperties: [StyleProperty] = [], defaultStyle: AnnotationStyle = .default, iconColor: String = "#8E9AAF",
         propertyTitles: [StyleProperty: String] = [:], hint: String = "", inspector: InspectorPanel? = nil) {
        self.hint = hint.isEmpty ? Self.defaultHints[id] ?? "" : hint
        self.inspector = inspector
        self.propertyTitles = propertyTitles
        self.iconColor = RGBAColor(hex: iconColor) ?? .black
        self.id = id
        self.title = title
        self.symbol = symbol
        self.key = key
        self.kind = kind
        self.styleProperties = styleProperties
        self.defaultStyle = defaultStyle
    }
}

extension EditorToolDescriptor {
    /// One line on what each tool does, shown beside its name in the options bar.
    static let defaultHints: [String: String] = [
        "pointer": "Click an object to move, resize or turn it",
        "selectRect": "Drag an area, then crop, copy or delete it",
        "selectFreehand": "Draw around the part you want",
        "rectangle": "Drag on the picture to draw",
        "roundedRectangle": "Drag to draw a box with soft corners",
        "ellipse": "Drag to draw, Shift for a circle",
        "line": "Drag to draw, Shift to snap",
        "arrow": "Drag from tail to tip",
        "doubleArrow": "Drag to draw an arrow with two heads",
        "pencil": "Draw freehand",
        "highlighter": "Drag across text to mark it",
        "fill": "Click an area to fill it",
        "text": "Click to type",
        "callout": "Drag to draw a bubble that points at something",
        "ovalCallout": "Drag to draw a round bubble",
        "step": "Click to add 1, 2, 3",
        "stepLetter": "Click to add A, B, C",
        "spotlight": "Dim everything except the area you draw",
        "magnifier": "Drag to add a zoom lens",
        "redactBrush": "Paint over private details",
        "blur": "Drag over private info",
        "pixelate": "Drag over private info",
        "hideText": "Click the words you want to hide",
        "smartMarker": "Drag across words to highlight them, neatly, line by line",
        "extractText": "Drag over text to copy the words",
        "pickColor": "Click any pixel to copy its color",
    ]
}

public enum EditorToolRegistry {
    private static let outline: [StyleProperty] = [.stroke, .fill, .width, .opacity, .dash, .halo]
    private static let marker = RGBAColor(hex: "#FFE600FF") ?? .white

    public static let pointer = EditorToolDescriptor(
        id: "pointer", title: "Select Object", symbol: "cursorarrow", key: "v", kind: .object,
        styleProperties: StyleProperty.allCases, iconColor: "#5B9DFF")
    public static let rectangleSelect = EditorToolDescriptor(id: "selectRect", title: "Rectangle Select", symbol: "rectangle.dashed", key: "s", iconColor: "#30B0C7")
    public static let freehandSelect = EditorToolDescriptor(id: "selectFreehand", title: "Freehand Select", symbol: "lasso", key: "f", iconColor: "#AF7BFF")
    public static let rectangle = EditorToolDescriptor(
        id: "rectangle", title: "Rectangle", symbol: "rectangle", key: "r", kind: .draw, styleProperties: outline, iconColor: "#FF5A4F")
    public static let roundedRectangle = EditorToolDescriptor(
        id: "roundedRectangle", title: "Rounded Rectangle", symbol: "rectangle.roundedtop", key: "u", kind: .draw,
        styleProperties: outline + [.cornerRadius], defaultStyle: AnnotationStyle(strokeColor: AnnotationStyle.defaultStroke, cornerRadius: 24), iconColor: "#FF9F0A")
    public static let ellipse = EditorToolDescriptor(
        id: "ellipse", title: "Ellipse", symbol: "circle", key: "o", kind: .draw, styleProperties: outline, iconColor: "#34C759")
    private static let lineProperties: [StyleProperty] = [.stroke, .width, .opacity, .dash, .endHead, .startHead, .sketchy, .halo]
    private static let lineTitles: [StyleProperty: String] = [.endHead: "Head", .startHead: "Tail"]
    public static let line = EditorToolDescriptor(
        id: "line", title: "Line", symbol: "line.diagonal", key: "l", kind: .draw, styleProperties: lineProperties,
        defaultStyle: AnnotationStyle(strokeColor: AnnotationStyle.defaultStroke, lineWidth: 5),
        iconColor: "#64D2FF", propertyTitles: lineTitles)
    public static let arrow = EditorToolDescriptor(
        id: "arrow", title: "Arrow", symbol: "arrow.up.right", key: "a", kind: .draw, styleProperties: lineProperties,
        defaultStyle: AnnotationStyle(strokeColor: AnnotationStyle.defaultStroke, lineWidth: 5, endHead: .filled),
        iconColor: "#FF375F", propertyTitles: lineTitles)
    public static let curvedArrow = EditorToolDescriptor(
        id: "curvedArrow", title: "Curved", symbol: "arrow.turn.up.right", key: "⇧a", kind: .draw, styleProperties: lineProperties,
        defaultStyle: AnnotationStyle(strokeColor: AnnotationStyle.defaultStroke, lineWidth: 5, endHead: .filled),
        iconColor: "#FF6B9D", propertyTitles: lineTitles,
        hint: "Drag to draw. Then drag the middle point to shape the curve, or double-click the line to add more points")
    public static let doubleArrow = EditorToolDescriptor(
        id: "doubleArrow", title: "Double Arrow", symbol: "arrow.left.and.right", key: "d", kind: .draw,
        styleProperties: lineProperties,
        defaultStyle: AnnotationStyle(strokeColor: AnnotationStyle.defaultStroke, lineWidth: 5, startHead: .filled, endHead: .filled),
        iconColor: "#BF5AF2", propertyTitles: lineTitles)
    public static let pencil = EditorToolDescriptor(
        id: "pencil", title: "Pencil", symbol: "pencil", key: "p", kind: .draw, styleProperties: [.stroke, .width, .opacity],
        defaultStyle: AnnotationStyle(strokeColor: AnnotationStyle.defaultStroke, lineWidth: 5), iconColor: "#D9A441")
    public static let highlighter = EditorToolDescriptor(
        id: "highlighter", title: "Highlighter", symbol: "highlighter", key: "h", kind: .draw, styleProperties: [.stroke, .opacity],
        defaultStyle: AnnotationStyle(strokeColor: marker, lineWidth: 0, opacity: 0.6), iconColor: "#F2E94E")

    private static let white = RGBAColor.white
    public static let text = EditorToolDescriptor(
        id: "text", title: "Text", symbol: "textformat", key: "t", kind: .draw,
        styleProperties: [.stroke, .fill, .width, .fontName, .fontSize, .bold, .italic, .underline, .strikethrough, .alignment, .textOutline, .textShadow, .lineSpacing, .letterSpacing, .opacity],
        defaultStyle: AnnotationStyle(strokeColor: AnnotationStyle.defaultStroke, lineWidth: 0, fontSize: 32),
        iconColor: "#0A84FF", propertyTitles: [.stroke: "Text", .fill: "Background", .width: "Border"])
    private static let bubbleProperties: [StyleProperty] = [.fill, .stroke, .width, .textColor, .fontName, .fontSize, .bold, .italic, .alignment]
    private static let bubbleStyle = AnnotationStyle(
        strokeColor: AnnotationStyle.defaultStroke, fillColor: RGBAColor(hex: "#FFF7B2FF") ?? .white, lineWidth: 3,
        cornerRadius: 20, fontSize: 28)
    private static let bubbleTitles: [StyleProperty: String] = [.fill: "Bubble", .stroke: "Border", .width: "Weight", .textColor: "Text"]
    public static let callout = EditorToolDescriptor(
        id: "callout", title: "Speech Bubble", symbol: "text.bubble", key: "c", kind: .draw,
        styleProperties: bubbleProperties + [.cornerRadius, .opacity], defaultStyle: bubbleStyle,
        iconColor: "#E879F9", propertyTitles: bubbleTitles.merging([.cornerRadius: "Corners"]) { a, _ in a })
    public static let ovalCallout = EditorToolDescriptor(
        id: "ovalCallout", title: "Oval Bubble", symbol: "bubble.left", key: "q", kind: .draw,
        styleProperties: bubbleProperties + [.opacity], defaultStyle: bubbleStyle,
        iconColor: "#818CF8", propertyTitles: bubbleTitles)
    public static let step = EditorToolDescriptor(
        id: "step", title: "Step Number", symbol: "1.circle", key: "n", kind: .draw,
        styleProperties: [.fill, .stroke, .fontSize, .opacity],
        defaultStyle: AnnotationStyle(strokeColor: white, fillColor: AnnotationStyle.defaultStroke, lineWidth: 0, fontSize: 28),
        iconColor: "#FF453A", propertyTitles: [.fill: "Circle", .stroke: "Number", .fontSize: "Size"])
    public static let stepLetter = EditorToolDescriptor(
        id: "stepLetter", title: "Step Letter", symbol: "a.circle", key: "k", kind: .draw,
        styleProperties: [.fill, .stroke, .fontSize, .opacity],
        defaultStyle: AnnotationStyle(strokeColor: white, fillColor: RGBAColor(hex: "#0A84FFFF") ?? .black, lineWidth: 0, fontSize: 28),
        iconColor: "#5E5CE6", propertyTitles: [.fill: "Circle", .stroke: "Letter", .fontSize: "Size"])

    public static let fill = EditorToolDescriptor(
        id: "fill", title: "Paint Bucket", symbol: "paintbrush.fill", key: "i", kind: .draw,
        styleProperties: [.stroke, .strength, .opacity],
        defaultStyle: AnnotationStyle(strokeColor: RGBAColor(hex: "#34C759FF") ?? .black, strength: 20),
        iconColor: "#FB7185", propertyTitles: [.stroke: "Fill color", .strength: "Tolerance"])
    private static let redactionTitles: [StyleProperty: String] = [.width: "Brush", .redaction: "Hide with", .strength: "Strength", .stroke: "Cover"]
    public static let redactBrush = EditorToolDescriptor(
        id: "redactBrush", title: "Redact Brush", symbol: "paintbrush.pointed", key: "e", kind: .draw,
        styleProperties: [.width, .redaction, .strength, .stroke, .opacity],
        defaultStyle: AnnotationStyle(strokeColor: .black, lineWidth: 30, strength: 14, redaction: .blur),
        iconColor: "#64748B", propertyTitles: redactionTitles)
    public static let hideText = EditorToolDescriptor(
        id: "hideText", title: "Hide Text", symbol: "text.viewfinder", key: "w", kind: .draw,
        styleProperties: [.redaction, .strength, .stroke],
        defaultStyle: AnnotationStyle(strokeColor: .black, strength: 14, redaction: .solid),
        iconColor: "#475569", propertyTitles: redactionTitles)
    public static let smartMarker = EditorToolDescriptor(
        id: "smartMarker", title: "Smart Marker", symbol: "highlighter", key: "⇧h", kind: .draw,
        styleProperties: [.stroke, .opacity],
        defaultStyle: AnnotationStyle(strokeColor: marker, lineWidth: 0, opacity: 0.6), iconColor: "#EAB308")
    public static let extractText = EditorToolDescriptor(
        id: "extractText", title: "Extract Text (OCR)", symbol: "doc.text.viewfinder", key: "j", kind: .draw, styleProperties: [],
        iconColor: "#22D3EE")
    public static let pickColor = EditorToolDescriptor(
        id: "pickColor", title: "Pick Color", symbol: "eyedropper", key: "y", kind: .draw, styleProperties: [],
        iconColor: "#F59E0B")
    public static let blur = EditorToolDescriptor(
        id: "blur", title: "Blur", symbol: "drop.fill", key: "b", kind: .draw, styleProperties: [.strength],
        defaultStyle: AnnotationStyle(strokeColor: AnnotationStyle.defaultStroke, strength: 12),
        iconColor: "#2DD4BF", propertyTitles: [.strength: "Blur"])
    public static let erase = EditorToolDescriptor(
        id: "erase", title: "Erase", symbol: "eraser.fill", key: "⇧x", kind: .draw, styleProperties: [.opacity],
        defaultStyle: AnnotationStyle(strokeColor: AnnotationStyle.defaultStroke),
        iconColor: "#F472B6", hint: "Drag over text or an object to fill the spot with the background around it")
    public static let pixelate = EditorToolDescriptor(
        id: "pixelate", title: "Pixelate", symbol: "square.grid.3x3.fill", key: "x", kind: .draw, styleProperties: [.strength],
        defaultStyle: AnnotationStyle(strokeColor: AnnotationStyle.defaultStroke, strength: 14),
        iconColor: "#A3E635", propertyTitles: [.strength: "Block size"])

    public static let stamp = EditorToolDescriptor(
        id: "stamp", title: "Stamp", symbol: "seal", key: "z", kind: .draw,
        styleProperties: [.stroke, .fill, .fontSize, .width, .opacity],
        defaultStyle: AnnotationStyle(strokeColor: AnnotationStyle.defaultStroke, fillColor: .clear, lineWidth: 4, fontSize: 64),
        iconColor: "#F97316", propertyTitles: [.stroke: "Color", .fill: "Badge", .fontSize: "Size", .width: "Weight"],
        hint: "Pick a stamp on the right, then click the picture", inspector: .stamps)
    public static let measure = EditorToolDescriptor(
        id: "measure", title: "Measure", symbol: "ruler", key: "⇧m", kind: .draw, styleProperties: [.stroke, .width, .fontSize],
        defaultStyle: AnnotationStyle(strokeColor: RGBAColor(hex: "#1D87A9FF") ?? .black, lineWidth: 3, fontSize: 28),
        iconColor: "#14B8A6", propertyTitles: [.stroke: "Color", .width: "Line", .fontSize: "Label"],
        hint: "Drag between two points to read a distance")
    public static let autoRedact = EditorToolDescriptor(
        id: "autoRedact", title: "Auto-redact", symbol: "wand.and.stars", key: "⇧e", kind: .object,
        iconColor: "#E11D48", hint: "Finds keys, passwords, emails, faces and other private details for you", inspector: .autoRedact)
    public static let adjust = EditorToolDescriptor(
        id: "adjust", title: "Adjust", symbol: "slider.horizontal.3", key: "", kind: .object,
        iconColor: "#8B5CF6", hint: "Brightness, contrast, saturation and sharpness", inspector: .adjust)
    public static let removeBackground = EditorToolDescriptor(
        id: "removeBackground", title: "Remove Background", symbol: "person.crop.circle.badge.minus", key: "", kind: .object,
        iconColor: "#06B6D4", hint: "Cut out the main subject", inspector: .removeBackground)

    /// The ribbon's sections, left to right. Every tool appears in exactly one.
    public static let groups: [[EditorToolDescriptor]] = [
        [pointer],
        [rectangleSelect, freehandSelect],
        [rectangle, roundedRectangle, ellipse],
        [line, arrow, curvedArrow, doubleArrow, measure, pencil],
        [text, callout, ovalCallout, step, stepLetter, stamp],
        [highlighter, smartMarker, redactBrush, hideText, autoRedact, extractText, pickColor, fill, blur, pixelate, erase, spotlight, magnifier],
        [adjust, removeBackground],
    ]

    /// Which tool draws each kind of shape, so selecting a shape can show that tool's properties and names.
    static let toolForShapeType: [String: EditorToolDescriptor] = [
        "rectangle": rectangle, "ellipse": ellipse, "line": line, "curve": curvedArrow, "pencil": pencil, "highlighter": highlighter,
        "text": text, "callout": callout, "step": step, "fill": fill, "blur": blur, "pixelate": pixelate, "smartErase": erase, "redactBrush": redactBrush, "spotlight": spotlight, "magnifier": magnifier,
        "stamp": stamp, "measure": measure,
    ]

    /// The properties that make sense for the selected shapes (the union, in the usual order) and their names.
    static func properties(forShapeTypes types: Set<String>) -> (properties: [StyleProperty], titles: [StyleProperty: String]) {
        let tools = types.compactMap { toolForShapeType[$0] }
        var offered = Set(tools.flatMap(\.styleProperties))
        if types.contains("rectangle") { offered.insert(.cornerRadius) }                      // rounded rectangles are rectangles
        let ordered = StyleProperty.allCases.filter { offered.contains($0) }
        // A single kind of shape keeps its tool's own names; mixed selections use the plain ones.
        let titles = tools.count == 1 && types.count == 1 ? tools[0].propertyTitles : [:]
        return (ordered, titles)
    }

    public static let spotlight = EditorToolDescriptor(
        id: "spotlight", title: "Spotlight", symbol: "viewfinder.circle", key: "g", kind: .draw,
        styleProperties: [.stroke, .opacity, .cornerRadius],
        defaultStyle: AnnotationStyle(strokeColor: .black, opacity: 0.6, cornerRadius: 0),
        iconColor: "#94A3B8", propertyTitles: [.stroke: "Dim color", .opacity: "Dimming", .cornerRadius: "Rounding"])
    public static let magnifier = EditorToolDescriptor(
        id: "magnifier", title: "Magnifier", symbol: "plus.magnifyingglass", key: "m", kind: .draw,
        styleProperties: [.stroke, .width, .zoom, .opacity],
        defaultStyle: AnnotationStyle(strokeColor: AnnotationStyle.defaultStroke, lineWidth: 4, strength: 2),
        iconColor: "#0EA5E9", propertyTitles: [.stroke: "Border"])

    /// Every tool, in ribbon order. (Derived from `groups`, so the ribbon, the Tools menu and Tab-cycling always agree.)
    public static let descriptors: [EditorToolDescriptor] = groups.flatMap { $0 }
    public static var defaultToolID: String { rectangleSelect.id }

    @MainActor
    static func makeTools() -> [any EditorTool] {
        [
            PointerTool(),
            SelectRectTool(),
            SelectFreehandTool(),
            ShapeDragTool(rectangle) { a, b, square in RectangleShape(rect: ShapeDragTool.rect(a, b, square: square)) },
            ShapeDragTool(roundedRectangle) { a, b, square in RectangleShape(rect: ShapeDragTool.rect(a, b, square: square)) },
            ShapeDragTool(ellipse) { a, b, circle in EllipseShape(rect: ShapeDragTool.rect(a, b, square: circle)) },
            ShapeDragTool(line) { a, b, snap in LineShape(start: a, end: ShapeDragTool.end(a, b, snap: snap)) },
            ShapeDragTool(arrow) { a, b, snap in LineShape(start: a, end: ShapeDragTool.end(a, b, snap: snap)) },
            ShapeDragTool(curvedArrow) { a, b, snap in CurvedLineShape.bent(from: a, to: ShapeDragTool.end(a, b, snap: snap)) },
            ShapeDragTool(doubleArrow) { a, b, snap in LineShape(start: a, end: ShapeDragTool.end(a, b, snap: snap)) },
            MeasureTool(),
            PencilTool(),
            TextTool(),
            CalloutTool(callout, oval: false),
            CalloutTool(ovalCallout, oval: true),
            StepTool(step, letters: false),
            StepTool(stepLetter, letters: true),
            StampTool(),
            ShapeDragTool(highlighter) { a, b, square in HighlighterShape(rect: ShapeDragTool.rect(a, b, square: square)) },
            HideTextTool(descriptor: smartMarker, marks: true),
            RedactBrushTool(),
            HideTextTool(),
            AutoRedactTool(),
            ExtractTextTool(),
            EyedropperTool(),
            FillTool(),
            ShapeDragTool(blur) { a, b, _ in BlurShape(rect: ShapeDragTool.rect(a, b, square: false)) },
            ShapeDragTool(pixelate) { a, b, _ in PixelateShape(rect: ShapeDragTool.rect(a, b, square: false)) },
            ShapeDragTool(erase) { a, b, _ in SmartEraseShape(rect: ShapeDragTool.rect(a, b, square: false)) },
            ShapeDragTool(spotlight) { a, b, square in SpotlightShape(rect: ShapeDragTool.rect(a, b, square: square)) },
            ShapeDragTool(magnifier) { a, b, square in MagnifierShape(rect: ShapeDragTool.rect(a, b, square: square)) },
            PanelTool(adjust),
            CutoutTool(),
        ]
    }
}

/// Where each tool's remembered look lives in Settings. Setting ids are generated from the tool list.
public enum ToolStyleSetting {
    public static func id(_ tool: EditorToolDescriptor, _ property: StyleProperty) -> String { "editor.tool.\(tool.id).\(property.rawValue)" }
    /// The outline's color is stored next to its width.
    public static func outlineColorID(_ tool: EditorToolDescriptor) -> String { id(tool, .textOutline) + ".color" }
    /// The band around a line or shape keeps its color next to its width, too.
    public static func haloColorID(_ tool: EditorToolDescriptor) -> String { id(tool, .halo) + ".color" }

    @MainActor
    static func style(for tool: EditorToolDescriptor, settings: SettingsStore?) -> AnnotationStyle {
        var style = tool.defaultStyle
        guard let settings else { return style }
        for property in tool.styleProperties {
            let key = id(tool, property)
            switch property {
            case .stroke: style.strokeColor = RGBAColor(hex: settings.string(key)) ?? style.strokeColor
            case .fill: style.fillColor = RGBAColor(hex: settings.string(key)) ?? style.fillColor
            case .width: style.lineWidth = AnnotationStyle.clampWidth(Double(settings.int(key)))
            case .opacity: style.opacity = min(max(settings.double(key), 0), 1)
            case .dash: style.dash = DashStyle(rawValue: settings.string(key)) ?? style.dash
            case .cornerRadius: style.cornerRadius = Double(settings.int(key))
            case .fontName: style.fontName = settings.string(key)
            case .fontSize: style.fontSize = Double(settings.int(key))
            case .bold: style.bold = settings.bool(key)
            case .italic: style.italic = settings.bool(key)
            case .alignment: style.alignment = TextAlignment(rawValue: settings.string(key)) ?? style.alignment
            case .strength, .zoom: style.strength = Double(settings.int(key))
            case .textColor: style.textColor = RGBAColor(hex: settings.string(key)) ?? style.textColor
            case .startHead: style.startHead = ArrowHeadStyle(rawValue: settings.string(key)) ?? style.startHead
            case .endHead: style.endHead = ArrowHeadStyle(rawValue: settings.string(key)) ?? style.endHead
            case .redaction: style.redaction = RedactionMode(rawValue: settings.string(key)) ?? style.redaction
            case .underline: style.underline = settings.bool(key)
            case .strikethrough: style.strikethrough = settings.bool(key)
            case .textOutline:
                style.textOutlineWidth = Double(settings.int(key))
                if settings.registry.definition(for: outlineColorID(tool)) != nil { style.textOutlineColor = RGBAColor(hex: settings.string(outlineColorID(tool))) ?? style.textOutlineColor }
            case .textShadow: style.textShadow = settings.bool(key)
            case .lineSpacing: style.lineSpacing = Double(settings.int(key))
            case .letterSpacing: style.letterSpacing = Double(settings.int(key))
            case .sketchy: style.sketchy = settings.bool(key)
            case .halo:
                style.outlineWidth = Double(settings.int(key))
                if settings.registry.definition(for: haloColorID(tool)) != nil { style.outlineColor = RGBAColor(hex: settings.string(haloColorID(tool))) ?? style.outlineColor }
            }
        }
        return style
    }

    @MainActor
    static func save(_ style: AnnotationStyle, for tool: EditorToolDescriptor, settings: SettingsStore?) {
        guard let settings, tool.kind == .draw else { return }
        for property in tool.styleProperties {
            let key = id(tool, property)
            switch property {
            case .stroke: settings.set(style.strokeColor.hex, for: key)
            case .fill: settings.set(style.fillColor.hex, for: key)
            case .width: settings.set(Int(style.lineWidth.rounded()), for: key)
            case .opacity: settings.set(style.opacity, for: key)
            case .dash: settings.set(style.dash.rawValue, for: key)
            case .cornerRadius: settings.set(Int(style.cornerRadius.rounded()), for: key)
            case .fontName: settings.set(style.fontName, for: key)
            case .fontSize: settings.set(Int(style.fontSize.rounded()), for: key)
            case .bold: settings.set(style.bold, for: key)
            case .italic: settings.set(style.italic, for: key)
            case .alignment: settings.set(style.alignment.rawValue, for: key)
            case .strength, .zoom: settings.set(Int(style.strength.rounded()), for: key)
            case .textColor: settings.set(style.textColor.hex, for: key)
            case .startHead: settings.set(style.startHead.rawValue, for: key)
            case .endHead: settings.set(style.endHead.rawValue, for: key)
            case .redaction: settings.set(style.redaction.rawValue, for: key)
            case .underline: settings.set(style.underline, for: key)
            case .strikethrough: settings.set(style.strikethrough, for: key)
            case .textOutline:
                settings.set(Int(style.textOutlineWidth.rounded()), for: key)
                if settings.registry.definition(for: outlineColorID(tool)) != nil { settings.set(style.textOutlineColor.hex, for: outlineColorID(tool)) }
            case .textShadow: settings.set(style.textShadow, for: key)
            case .lineSpacing: settings.set(Int(style.lineSpacing.rounded()), for: key)
            case .letterSpacing: settings.set(Int(style.letterSpacing.rounded()), for: key)
            case .sketchy: settings.set(style.sketchy, for: key)
            case .halo:
                settings.set(Int(style.outlineWidth.rounded()), for: key)
                if settings.registry.definition(for: haloColorID(tool)) != nil { settings.set(style.outlineColor.hex, for: haloColorID(tool)) }
            }
        }
    }
}
