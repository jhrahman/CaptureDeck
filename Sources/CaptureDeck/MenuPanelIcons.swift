import EditorEngine
import SwiftUI

/// The panel's line icons, from the design's vector artwork (on a 28 point grid for tiles, 24 for rows).
struct MenuIcon: View {
    struct Layer {
        enum Paint { case stroke, dashed, fill, softFill }
        var data: String
        var paint = Paint.stroke
        var accent = false
    }
    let layers: [Layer]
    var grid: CGFloat = 24
    var line: CGFloat = 1.7

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / grid
            context.scaleBy(x: scale, y: scale)
            for layer in layers {
                let path = Path(SVGPathParser.path(layer.data))
                let shading: GraphicsContext.Shading = layer.accent ? .color(MenuPalette.accentText) : .foreground
                switch layer.paint {
                case .stroke: context.stroke(path, with: shading, style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round))
                case .dashed: context.stroke(path, with: shading, style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round, dash: [3, 2.5]))
                case .fill: context.fill(path, with: shading)
                case .softFill: context.fill(path, with: .color(MenuPalette.accentText.opacity(0.4)))
                }
            }
        }
        .accessibilityHidden(true)
    }

    // Shapes written as path data.
    private static func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double) -> String {
        "M\(x + r) \(y)h\(w - 2 * r)a\(r) \(r) 0 0 1 \(r) \(r)v\(h - 2 * r)a\(r) \(r) 0 0 1 \(-r) \(r)h\(-(w - 2 * r))a\(r) \(r) 0 0 1 \(-r) \(-r)v\(-(h - 2 * r))a\(r) \(r) 0 0 1 \(r) \(-r)z"
    }
    private static func circle(_ x: Double, _ y: Double, _ r: Double) -> String {
        "M\(x - r) \(y)a\(r) \(r) 0 1 0 \(2 * r) 0a\(r) \(r) 0 1 0 \(-2 * r) 0z"
    }

    static func capture(_ id: String) -> [Layer] {
        switch id {
        case "region": [Layer(data: rect(5, 6, 18, 16, 2), paint: .dashed),
                        Layer(data: circle(5, 6, 1.5) + circle(23, 6, 1.5) + circle(5, 22, 1.5) + circle(23, 22, 1.5), paint: .fill, accent: true)]
        case "fullScreen": [Layer(data: "M4 10V6a2 2 0 0 1 2-2h4M18 4h4a2 2 0 0 1 2 2v4M24 18v4a2 2 0 0 1-2 2h-4M10 24H6a2 2 0 0 1-2-2v-4"),
                            Layer(data: rect(10, 11, 8, 6, 1.2), paint: .softFill)]
        case "activeWindow": [Layer(data: rect(4, 5, 20, 18, 2.5) + "M4 10.5h20"), Layer(data: circle(7.5, 7.8, 0.9), paint: .fill)]
        case "windowObject": [Layer(data: rect(4, 6, 13, 11, 2)), Layer(data: "M15 14l8.5 3.4-3.7 1.5-1.5 3.7z", paint: .fill)]
        case "scrollingWindow": [Layer(data: rect(7, 4, 14, 20, 2)), Layer(data: "M14 10v8M11 15l3 3 3-3", accent: true)]
        case "freehand": [Layer(data: "M7 16C4 11 8 6 14 6s10 3 8 8-8 3-9 7c0 2 3 2.5 5 1")]
        case "fixedSize": [Layer(data: rect(6, 8, 16, 14, 1.5)), Layer(data: "M6 4h16M6 3v2M22 3v2M25.5 8v14M24.5 8h2M24.5 22h2", accent: true)]
        case "allDisplays": [Layer(data: rect(2.5, 7, 14, 11, 1.5)), Layer(data: rect(11.5, 11, 14, 11, 1.5))]
        default: [Layer(data: rect(5, 6, 18, 16, 2))]
        }
    }

    static let repeatLast = [Layer(data: "M4 12a8 8 0 1 0 2.6-5.9M4 4v4h4")]
    static let grabText = [Layer(data: "M4 8V5a1 1 0 0 1 1-1h3M16 4h3a1 1 0 0 1 1 1v3M20 16v3a1 1 0 0 1-1 1h-3M8 20H5a1 1 0 0 1-1-1v-3M9 9h6M12 9v6")]
    static let editor = [Layer(data: "M4 20h4L19 9l-4-4L4 16z")]
    static let studio = [Layer(data: "M4 6h16v12H4zM8 6v12M16 6v12")]
    static let history = [Layer(data: circle(12, 12, 8.5) + "M12 7.5V12l3 2")]
    static let clipboard = [Layer(data: "M9 4h6v3H9zM7 5.5H6a1 1 0 0 0-1 1V20a1 1 0 0 0 1 1h12a1 1 0 0 0 1-1V6.5a1 1 0 0 0-1-1h-1")]
    static let pin = [Layer(data: "M12 16v5M8 3h8l-1 6 3 3H6l3-3z")]
    static let folder = [Layer(data: "M3 7a1 1 0 0 1 1-1h5l2 2h8a1 1 0 0 1 1 1v9a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1z")]
    static let system = [Layer(data: circle(12, 12, 8)), Layer(data: "M12 4a8 8 0 0 1 0 16z", paint: .fill)]
    static let sun = [Layer(data: circle(12, 12, 4) + "M12 2v2M12 20v2M4.93 4.93l1.41 1.41M17.66 17.66l1.41 1.41M2 12h2M20 12h2M6.34 17.66l-1.41 1.41M19.07 4.93l-1.41 1.41")]
    static let moon = [Layer(data: "M12 3a6 6 0 0 0 9 9 9 9 0 1 1-9-9z")]
    static let gear = [Layer(data: "M12.22 2h-.44a2 2 0 0 0-2 2v.18a2 2 0 0 1-1 1.73l-.43.25a2 2 0 0 1-2 0l-.15-.08a2 2 0 0 0-2.73.73l-.22.38a2 2 0 0 0 .73 2.73l.15.1a2 2 0 0 1 1 1.72v.51a2 2 0 0 1-1 1.74l-.15.09a2 2 0 0 0-.73 2.73l.22.38a2 2 0 0 0 2.73.73l.15-.08a2 2 0 0 1 2 0l.43.25a2 2 0 0 1 1 1.73V20a2 2 0 0 0 2 2h.44a2 2 0 0 0 2-2v-.18a2 2 0 0 1 1-1.73l.43-.25a2 2 0 0 1 2 0l.15.08a2 2 0 0 0 2.73-.73l.22-.39a2 2 0 0 0-.73-2.73l-.15-.08a2 2 0 0 1-1-1.74v-.5a2 2 0 0 1 1-1.74l.15-.09a2 2 0 0 0 .73-2.73l-.22-.38a2 2 0 0 0-2.73-.73l-.15.08a2 2 0 0 1-2 0l-.43-.25a2 2 0 0 1-1-1.73V4a2 2 0 0 0-2-2z" + circle(12, 12, 3))]
}
