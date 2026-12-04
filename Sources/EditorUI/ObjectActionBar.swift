import DesignSystem
import SwiftUI

/// The small bar that floats next to the selected object (or objects): duplicate, layer order and delete, right where the pointer is.
@MainActor
final class ObjectBarModel: ObservableObject {
    /// The selected object's turn in degrees; nil when there are several, or it cannot be turned.
    @Published var angle: Int?
}

struct ObjectActionBar: View {
    static let size = CGSize(width: 4 * 30 + 3 * 2 + 12 + 46, height: 36)
    @ObservedObject var model: ObjectBarModel
    var perform: (ToolOptionsModel.ObjectAction) -> Void

    var body: some View {
        HStack(spacing: 2) {
            Text(model.angle.map { "\($0)°" } ?? "–").font(.system(size: 12)).monospacedDigit()
                .foregroundStyle(Color(editor: EditorTheme.muted)).frame(width: 40)
                .help("How far the object is turned. Drag the round handle above it to turn it; hold Shift for steps of 15°.")
            button("plus.square.on.square", "Duplicate (⌘J)", .duplicate)
            button("square.3.layers.3d.top.filled", "Bring to Front", .bringToFront)
            button("square.3.layers.3d.bottom.filled", "Send to Back", .sendToBack)
            button("trash", "Delete (⌫)", .delete)
        }
        .padding(.horizontal, 6)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(editor: EditorTheme.panel)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color(editor: EditorTheme.border)))
        .shadow(color: .black.opacity(0.22), radius: 8, y: 3)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Selected object")
    }

    private func button(_ symbol: String, _ help: String, _ action: ToolOptionsModel.ObjectAction) -> some View {
        ObjectBarButton(symbol: symbol, help: help) { perform(action) }
    }
}

private struct ObjectBarButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .regular))
                .foregroundStyle(Color(editor: hovering ? EditorTheme.text : EditorTheme.muted))
                .frame(width: 30, height: 28)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hovering ? Color(editor: EditorTheme.chip) : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help).accessibilityLabel(help)
    }
}
