import AppKit
import CoreModels
import EditorEngine
import SwiftUI

/// The system's screen eyedropper: a magnifier that picks any colour on any screen. It needs no permission. Replaceable in tests.
@MainActor
enum ScreenColorSampler {
    static var pick: (@escaping @MainActor (RGBAColor) -> Void) -> Void = { done in
        let sampler = NSColorSampler()
        sampler.show { picked in
            _ = sampler                                         // keep it alive until the user has picked or pressed Esc
            guard let color = picked?.usingColorSpace(.sRGB) else { return }
            let result = RGBAColor(red: color.redComponent, green: color.greenComponent, blue: color.blueComponent, alpha: 1)
            MainActor.assumeIsolated { done(result) }
        }
    }
}

/// Reports a right-click (or Control-click) and lets every other click through to what is underneath.
private struct RightClickCatcher: NSViewRepresentable {
    let action: () -> Void

    func makeNSView(context: Context) -> Catcher { Catcher() }
    func updateNSView(_ view: Catcher, context: Context) { view.action = action }

    final class Catcher: NSView {
        var action: () -> Void = {}

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent,
                  event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control)) else { return nil }
            return super.hitTest(point)
        }
        override func rightMouseDown(with event: NSEvent) { action() }
        override func mouseDown(with event: NSEvent) { action() }
    }
}

/// The colours used lately (picked from the picture, the screen, the palette or typed), newest first, kept between launches.
/// Shared by every colour button and the Pick Color bar, so a colour found once is one click away everywhere.
@MainActor
enum RecentColors {
    static var defaults = UserDefaults.standard
    private static let key = "editor.recentColors"
    static let limit = 8

    static var all: [RGBAColor] {
        (defaults.stringArray(forKey: key) ?? []).compactMap { RGBAColor(hex: $0) }
    }

    static func add(_ color: RGBAColor) {
        guard color.alpha > 0 else { return }
        let opaque = RGBAColor(red: color.red, green: color.green, blue: color.blue, alpha: 1)
        var list = all.filter { $0 != opaque }
        list.insert(opaque, at: 0)
        defaults.set(list.prefix(limit).map(\.hex), forKey: key)
    }
}

/// A colour button that opens a palette of ready colours (one click), with the full colour panel one step further.
/// Right-click it to pick a colour from the screen straight into it.
struct ColorSwatchButton: View {
    @Binding var color: RGBAColor
    var allowsClear: Bool
    var help: String
    /// What "no colour" is called: "No fill" for a shape's inside, "Transparent" for the paint bucket.
    var clearTitle = "No fill"
    /// Called after a colour was chosen with one deliberate action (a swatch, a recent colour, a typed code, the screen), but not
    /// while a custom colour is still being dragged around. Lets a bar apply the colour straight away.
    var onChosen: (() -> Void)?
    @State private var open = false
    @State private var recents: [RGBAColor] = []
    @State private var hexText = ""
    @State private var openedWith: RGBAColor?
    @FocusState private var hexFocused: Bool

    static let palette: [RGBAColor] = [
        "#FF3B30", "#FF9500", "#FFCC00", "#34C759", "#00C7BE", "#0A84FF", "#5E5CE6", "#BF5AF2",
        "#FF2D92", "#A2845E", "#000000", "#3A3A3C", "#8E8E93", "#C7C7CC", "#FFFFFF", "#FFF200",
    ].compactMap { RGBAColor(hex: $0) }

    var body: some View {
        Button { open.toggle() } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 5).fill(Color(white: 0.5).opacity(0.25))
                if color.alpha > 0 {
                    RoundedRectangle(cornerRadius: 4).fill(swiftUIColor(color)).padding(3)
                } else {
                    Image(systemName: "nosign").foregroundStyle(.secondary)
                }
            }
            .frame(width: 34, height: 22)
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.primary.opacity(0.25), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .overlay(RightClickCatcher { pickFromScreen() })
        .help("\(help) · click for colors, right-click to pick one from the screen").accessibilityLabel(help)
        .popover(isPresented: $open, arrowEdge: .bottom) { palettePanel }
        .onChange(of: open) { isOpen in
            if isOpen {
                recents = RecentColors.all; hexText = ColorText.hex(color); openedWith = color
            } else if let openedWith, openedWith != color {
                RecentColors.add(color)                  // also remembers a colour dragged around in the custom panel
            }
        }
    }

    private var palettePanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(24), spacing: 6), count: 8), spacing: 6) {
                ForEach(Array(Self.palette.enumerated()), id: \.offset) { _, swatch in
                    Button {
                        use(swatch); open = false
                    } label: {
                        RoundedRectangle(cornerRadius: 5).fill(swiftUIColor(swatch))
                            .frame(width: 24, height: 24)
                            .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.primary.opacity(isCurrent(swatch) ? 0.9 : 0.25), lineWidth: isCurrent(swatch) ? 2 : 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(swatch.hex)
                }
            }
            if !recents.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Recent").font(.caption).foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        ForEach(Array(recents.enumerated()), id: \.offset) { _, swatch in
                            Button { use(swatch); open = false } label: {
                                Circle().fill(swiftUIColor(swatch)).frame(width: 18, height: 18)
                                    .overlay(Circle().stroke(Color.primary.opacity(isCurrent(swatch) ? 0.9 : 0.3), lineWidth: isCurrent(swatch) ? 2 : 1))
                            }
                            .buttonStyle(.plain)
                            .help(swatch.hex.prefix(7).uppercased()).accessibilityLabel(String(swatch.hex.prefix(7)))
                        }
                    }
                }
            }
            HStack(spacing: 8) {
                TextField("#RRGGBB", text: $hexText)
                    .textFieldStyle(.roundedBorder).font(.system(size: 12, design: .monospaced)).frame(width: 96)
                    .focused($hexFocused).onSubmit { commitHex() }
                    .help("Type or paste a color code, then press Return")
                Button { pickFromScreen() } label: {
                    Label("Pick from screen", systemImage: "eyedropper").frame(maxWidth: .infinity)
                }
            }
            .controlSize(.regular)
            HStack(spacing: 8) {
                Text("Custom").font(.caption).foregroundStyle(.secondary)
                ColorPicker("Custom color", selection: Binding(get: { swiftUIColor(color) }, set: { color = rgba($0) }), supportsOpacity: true)
                    .labelsHidden()
                Spacer()
                if allowsClear {
                    Button(clearTitle) { color = .clear; open = false }.controlSize(.small)
                }
            }
        }
        .padding(12)
    }

    /// A deliberate choice: apply it, remember it, and tell the bar.
    private func use(_ chosen: RGBAColor) {
        var new = chosen
        if color.alpha > 0 && color.alpha < 1 { new.alpha = color.alpha }      // keep the current transparency
        color = new
        hexText = ColorText.hex(new)
        RecentColors.add(new)
        openedWith = new                              // already remembered: closing the popover must not add it again
        onChosen?()
    }

    /// Return in the code field: accepts "#RRGGBB", "RRGGBB" and the short "#RGB".
    private func commitHex() {
        var text = hexText.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        if text.count == 3 { text = text.map { "\($0)\($0)" }.joined() }
        guard text.count == 6, let parsed = RGBAColor(hex: text) else {
            hexText = ColorText.hex(color)                                       // not a colour: put the current one back
            return
        }
        use(parsed)
        open = false
    }

    private func pickFromScreen() {
        open = false
        ScreenColorSampler.pick { use($0) }
    }

    private func isCurrent(_ swatch: RGBAColor) -> Bool {
        abs(color.red - swatch.red) < 0.01 && abs(color.green - swatch.green) < 0.01 && abs(color.blue - swatch.blue) < 0.01 && color.alpha > 0
    }
}

/// Chooses an arrow's head or tail from small pictures of each design.
struct HeadPickerButton: View {
    var current: ArrowHeadStyle
    var atStart: Bool
    var color: RGBAColor
    var set: (ArrowHeadStyle) -> Void
    @State private var open = false

    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 4) {
                HeadGlyph(kind: current, atStart: atStart, color: swiftUIColor(color))
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 6).frame(height: 22)
            .background(RoundedRectangle(cornerRadius: 5).fill(Color(white: 0.5).opacity(0.2)))
        }
        .buttonStyle(.plain)
        .help(atStart ? "Tail: \(current.title)" : "Head: \(current.title)")
        .accessibilityLabel(atStart ? "Tail style, \(current.title)" : "Head style, \(current.title)")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(spacing: 4) {
                ForEach(ArrowHeadStyle.allCases, id: \.self) { kind in
                    Button { set(kind); open = false } label: {
                        HStack(spacing: 10) {
                            HeadGlyph(kind: kind, atStart: atStart, color: .primary)
                            Text(kind.title).font(.system(size: 12))
                            Spacer(minLength: 0)
                            if kind == current { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)) }
                        }
                        .padding(.horizontal, 8).frame(width: 170, height: 26)
                        .background(RoundedRectangle(cornerRadius: 5).fill(kind == current ? Color.accentColor.opacity(0.18) : .clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(8)
        }
    }
}

/// A short line with the given end design, drawn the way the canvas draws it.
struct HeadGlyph: View {
    var kind: ArrowHeadStyle
    var atStart: Bool
    var color: Color

    var body: some View {
        Canvas { context, size in
            let y = size.height / 2
            let left = CGPoint(x: 2, y: y), right = CGPoint(x: size.width - 2, y: y)
            let tip = atStart ? left : right, tail = atStart ? right : left
            var line = Path(); line.move(to: left); line.addLine(to: right)
            context.stroke(line, with: .color(color), lineWidth: 1.6)
            let dir: CGFloat = tip.x > tail.x ? 1 : -1
            func p(_ along: CGFloat, _ across: CGFloat) -> CGPoint { CGPoint(x: tip.x - dir * along, y: tip.y + across) }
            var head = Path()
            switch kind {
            case .none: break
            case .open:
                head.move(to: p(6, -4)); head.addLine(to: tip); head.addLine(to: p(6, 4))
                context.stroke(head, with: .color(color), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
            case .filled:
                head.move(to: tip); head.addLine(to: p(7, -4)); head.addLine(to: p(7, 4)); head.closeSubpath()
                context.fill(head, with: .color(color))
            case .diamond:
                head.move(to: tip); head.addLine(to: p(4, -3.5)); head.addLine(to: p(8, 0)); head.addLine(to: p(4, 3.5)); head.closeSubpath()
                context.fill(head, with: .color(color))
            case .dot:
                context.fill(Path(ellipseIn: CGRect(x: p(3, 0).x - 3.5, y: y - 3.5, width: 7, height: 7)), with: .color(color))
            case .bar:
                head.move(to: p(0, -5)); head.addLine(to: p(0, 5))
                context.stroke(head, with: .color(color), lineWidth: 2)
            }
        }
        .frame(width: 40, height: 14)
    }
}
