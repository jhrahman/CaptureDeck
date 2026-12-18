import DesignSystem
import SwiftUI

/// A titled group of controls in the panel on the right.
struct StudioCard<Content: View>: View {
    let title: String
    let symbol: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color(Theme.textSecondary))
            content()
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(Theme.raisedPanel)))
    }
}

/// A slider that changes the picture while it is dragged and makes one step of undo. Its value can be clicked to go back to normal.
struct StudioSlider: View {
    let title: String
    let value: Double
    let range: ClosedRange<Double>
    let neutral: Double
    var format: (Double) -> String = { String(format: "%.0f", $0 * 100) }
    let document: StudioDocument
    let set: (Double) -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 11)).frame(width: 66, alignment: .leading).lineLimit(1)
            Slider(value: Binding(get: { value }, set: set), in: range) { dragging in
                if dragging { document.beginGesture() } else { document.endGesture() }
            }
            .accessibilityLabel(title).accessibilityValue(format(value))
            Button { set(neutral) } label: {
                Text(format(value)).font(.system(size: 10, design: .monospaced)).frame(width: 42, alignment: .trailing)
                    .foregroundStyle(abs(value - neutral) > 0.0005 ? Color(Theme.accent) : Color(Theme.textSecondary))
            }
            .buttonStyle(.plain).help("Back to normal")
        }
    }
}
