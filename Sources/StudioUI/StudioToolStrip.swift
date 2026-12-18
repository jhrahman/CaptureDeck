import DesignSystem
import SwiftUI

extension StudioInspector {
    /// The tools across the top of the window. Each opens its own panel on the right.
    enum Tab: String, CaseIterable {
        case media = "Media", edit = "Clip", picture = "Crop", adjust = "Adjust", transitions = "Transitions", text = "Text", cutout = "Cutout", erase = "Erase", look = "Background", effects = "Effects", audio = "Audio", export = "Export", history = "History"

        var symbol: String {
            switch self {
            case .media: "photo.on.rectangle"
            case .edit: "scissors"
            case .picture: "crop"
            case .adjust: "slider.horizontal.3"
            case .transitions: "square.on.square"
            case .text: "textformat"
            case .cutout: "person.and.background.dotted"
            case .erase: "eraser"
            case .look: "rectangle.inset.filled"
            case .effects: "sparkles"
            case .audio: "waveform"
            case .export: "square.and.arrow.up"
            case .history: "clock.arrow.circlepath"
            }
        }

        var hint: String {
            switch self {
            case .media: "The videos and pictures in your video"
            case .edit: "Speed and trim of the picked clip"
            case .picture: "Crop, rotate and the shape of the video (C)"
            case .adjust: "Brightness, colour, focus and filters"
            case .transitions: "Blend one clip into the next, and fade in and out"
            case .text: "Titles, labels, pictures on top and captions (T)"
            case .cutout: "Remove the background behind people or things"
            case .erase: "Take out logos, watermarks and other things"
            case .look: "A background around the video"
            case .effects: "Zooms"
            case .audio: "Loudness and music"
            case .export: "Save the finished video"
            case .history: "Every change, to go back to (⌘Y)"
            }
        }
    }
}

struct StudioToolStrip: View {
    @ObservedObject var document: StudioDocument

    var body: some View {
        HStack(spacing: 4) {
            ForEach(StudioInspector.Tab.allCases, id: \.self) { tool in
                if tool == .export { Spacer(minLength: 12) }
                ToolButton(title: tool.rawValue, symbol: tool.symbol, selected: document.panel == tool) { document.panel = tool }
                    .help(tool.hint)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(Color(Theme.surface))
    }
}

/// An icon over its name, with hover, pressed and selected looks.
struct ToolButton: View {
    let title: String
    let symbol: String
    var selected = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol).font(.system(size: 15, weight: .medium)).frame(height: 18)
                Text(title).font(.system(size: 10, weight: selected ? .semibold : .regular)).lineLimit(1)
            }
            .frame(minWidth: 58, minHeight: 40)
            .foregroundStyle(selected ? Color(Theme.accent) : Color(Theme.textPrimary))
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(selected ? Color(Theme.accent).opacity(0.14) : Color.primary.opacity(hovering ? 0.08 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(title).accessibilityAddTraits(selected ? .isSelected : [])
    }
}
