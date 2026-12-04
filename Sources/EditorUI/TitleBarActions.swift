import AppKit
import DesignSystem
import SwiftUI

/// Remembers the two buttons the popovers hang from.
@MainActor
final class TitleBarAnchors {
    weak var share: NSView?
    weak var saveMore: NSView?
}

private struct AnchorReader: NSViewRepresentable {
    let onView: (NSView) -> Void
    func makeNSView(context: Context) -> NSView { let view = NSView(); DispatchQueue.main.async { onView(view) }; return view }
    func updateNSView(_ view: NSView, context: Context) { onView(view) }
}

/// Copy, Pin, Share and Save at the right of the title bar, drawn as the design has them: three neutral bordered buttons and one
/// teal Save button split in two (Save, and the arrow for formats and the editable project).
struct TitleBarActions: View {
    let anchors: TitleBarAnchors
    let copy: () -> Void
    let pin: () -> Void
    let share: () -> Void
    let save: () -> Void
    let saveMore: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            SecondaryAction(title: "Copy", icon: "copy", help: "Copy the picture (⌘C)", action: copy)
            SecondaryAction(title: "Pin", icon: "pin", help: "Pin the picture on top of every window", action: pin)
            SecondaryAction(title: "Share", icon: "share", chevron: true, help: "Share, show in Finder, or upload", action: share)
                .background(AnchorReader { anchors.share = $0 })
            HStack(spacing: 0) {
                PrimaryHalf(left: true, help: "Save (⌘S)", action: save) {
                    HStack(spacing: 8) { RibbonIcon(id: "save", size: 18); Text("Save").font(.system(size: 13, weight: .semibold)) }.padding(.horizontal, 14)
                }
                Rectangle().fill(Color.white.opacity(0.3)).frame(width: 1, height: 36)
                PrimaryHalf(left: false, help: "More ways to save: format, quality, editable project", action: saveMore) {
                    RibbonIcon(id: "chevron", size: 14).frame(width: 34)
                }
                .background(AnchorReader { anchors.saveMore = $0 })
                .accessibilityLabel("More ways to save")
            }
        }
        .padding(.horizontal, 4)
        .fixedSize()
    }
}

private struct SecondaryAction: View {
    let title: String
    let icon: String
    var chevron = false
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                RibbonIcon(id: icon, size: 18)
                Text(title).font(.system(size: 13, weight: .medium))
                if chevron { RibbonIcon(id: "chevron", size: 14) }
            }
            .foregroundStyle(Color(editor: EditorTheme.text))
            .padding(.horizontal, 14).frame(height: 36)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(editor: hovering ? EditorTheme.chip : EditorTheme.panelRaised)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color(editor: EditorTheme.border)))
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain).onHover { hovering = $0 }.help(help)
        .accessibilityLabel(title)
    }
}

private struct PrimaryHalf<Content: View>: View {
    let left: Bool
    let help: String
    let action: () -> Void
    @ViewBuilder let content: Content
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            content.foregroundStyle(.white).frame(height: 36)
                .background(UnevenRoundedRectangle(topLeadingRadius: left ? 10 : 0, bottomLeadingRadius: left ? 10 : 0,
                                                   bottomTrailingRadius: left ? 0 : 10, topTrailingRadius: left ? 0 : 10, style: .continuous)
                    .fill(hovering ? Color(red: 0.106, green: 0.498, blue: 0.624) : Color(nsColor: EditorTheme.primary)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }.help(help)
    }
}
