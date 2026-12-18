import CoreImage
import DesignSystem
import StudioEngine
import SwiftUI
import UniformTypeIdentifiers

/// A transition dragged from its panel onto the timeline travels as a short line of text.
enum TransitionDrag {
    private static let prefix = "capturedeck-transition:"
    static func text(_ kind: TransitionKind) -> String { prefix + kind.rawValue }
    static func kind(in text: String) -> TransitionKind? { text.hasPrefix(prefix) ? TransitionKind(rawValue: String(text.dropFirst(prefix.count))) : nil }
}

/// Filters, light, colour and focus of the picked clip.
struct StudioAdjustPanel: View {
    @ObservedObject var document: StudioDocument

    private var colors: ClipColors { document.activeLook.colors }
    private static let context = CIContext(options: [.cacheIntermediates: false])

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                if let name = document.activeClipName { Text(name).font(.system(size: 12, weight: .semibold)) }
                Spacer()
                Image(systemName: document.isComparing ? "eye.fill" : "eye")
                    .frame(width: 30, height: 28).background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.08)))
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { _ in document.setComparing(true) }.onEnded { _ in document.setComparing(false) })
                    .help("Hold to see the original (or hold \\)").accessibilityLabel("Hold to compare with the original")
            }
            StudioCard(title: "Filters", symbol: "camera.filters") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                    ForEach(ColorFilter.allCases, id: \.self) { filter in swatch(filter) }
                }
                if colors.filter != .none {
                    StudioSlider(title: "Strength", value: colors.strength, range: 0...1, neutral: 1, document: document) { v in document.setColors("Filter strength") { $0.strength = v } }
                }
            }
            StudioCard(title: "Light", symbol: "sun.max") {
                slider("Exposure", \.exposure)
                slider("Brightness", \.brightness)
                slider("Contrast", \.contrast)
                slider("Highlights", \.highlights)
                slider("Shadows", \.shadows)
            }
            StudioCard(title: "Colour", symbol: "paintpalette") {
                slider("Saturation", \.saturation)
                slider("Vibrance", \.vibrance)
                slider("Warmth", \.temperature)
                slider("Tint", \.tint)
            }
            StudioCard(title: "Focus", symbol: "camera.aperture") {
                slider("Sharpen", \.sharpen, range: 0...1)
                slider("Blur", \.blur, range: 0...1)
                slider("Vignette", \.vignette, range: 0...1)
            }
            HStack {
                Button("Reset") { document.setColors("Reset colours") { $0 = ClipColors() } }.disabled(colors.isNeutral)
                Spacer()
                if document.timeline.clips.count > 1 { Button("Apply to all clips") { document.applyLookToAllClips() } }
            }
        }
        .disabled(!document.isLoaded)
    }

    private func slider(_ title: String, _ path: WritableKeyPath<ClipColors, Double>, range: ClosedRange<Double> = -1...1) -> some View {
        StudioSlider(title: title, value: colors[keyPath: path], range: range, neutral: 0, document: document) { value in
            document.setColors(title) { $0[keyPath: path] = value }
        }
    }

    private func swatch(_ filter: ColorFilter) -> some View {
        let on = colors.filter == filter
        return Button { document.setColors("\(filter.title) filter") { $0.filter = filter; $0.strength = 1 } } label: {
            VStack(spacing: 3) {
                Group {
                    if let picture = preview(filter) { Image(nsImage: picture).resizable().aspectRatio(contentMode: .fill) }
                    else { Color.gray }
                }
                .frame(width: 52, height: 34).clipShape(RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(on ? Color(Theme.accent) : Color.primary.opacity(0.15), lineWidth: on ? 2.5 : 1))
                Text(filter.title).font(.system(size: 9, weight: on ? .bold : .regular))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel("\(filter.title) filter").accessibilityAddTraits(on ? .isSelected : [])
    }

    /// The frame near the playhead, small, with the filter on it.
    private func preview(_ filter: ColorFilter) -> NSImage? {
        let images = document.thumbnails
        guard !images.isEmpty else { return nil }
        let index = min(images.count - 1, max(0, Int(document.playhead / max(0.001, document.timeline.sourceDuration) * 36)))
        return FilterPreviews.image(images[index], filter: filter, context: Self.context)
    }
}

/// The filter swatches are drawn once for each picture, not on every redraw of the panel.
@MainActor
private enum FilterPreviews {
    private static var made: [ColorFilter: (source: NSImage, result: NSImage)] = [:]

    static func image(_ source: NSImage, filter: ColorFilter, context: CIContext) -> NSImage? {
        if let found = made[filter], found.source === source { return found.result }
        guard let cg = source.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let input = CIImage(cgImage: cg)
        guard let output = context.createCGImage(ClipColors.filtered(input, filter), from: input.extent) else { return nil }
        let result = NSImage(cgImage: output, size: .zero)
        made[filter] = (source, result)
        return result
    }
}

/// Blends between clips, and fades at the start and end.
struct StudioTransitionsPanel: View {
    @ObservedObject var document: StudioDocument
    @State private var length = ClipTransition.standard

    var body: some View {
        let joins = document.timeline.joins
        VStack(alignment: .leading, spacing: 14) {
            StudioCard(title: "Between two clips", symbol: "square.on.square") {
                if joins.isEmpty {
                    Text("Pick a transition and the video is split at the playhead to make room for it. To blend into another video or picture, add that first.")
                        .font(.system(size: 11)).foregroundStyle(Color(Theme.textSecondary)).fixedSize(horizontal: false, vertical: true)
                    Button { StudioMedia.choose(for: document) } label: { Label("Add a video or picture", systemImage: "plus").frame(maxWidth: .infinity) }
                } else {
                    Text("Where").font(.system(size: 11, weight: .medium)).foregroundStyle(Color(Theme.textSecondary))
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                        ForEach(Array(joins.enumerated()), id: \.element) { index, join in joinChip(index, join) }
                    }
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                    ForEach(TransitionKind.allCases, id: \.self) { kind in tile(kind) }
                }
                if let transition = document.activeTransition {
                    HStack(spacing: 8) {
                        Text("Length").font(.system(size: 11)).frame(width: 46, alignment: .leading)
                        Slider(value: $length, in: ClipTransition.shortest...ClipTransition.longest) { dragging in
                            if !dragging { document.setTransition(transition.kind, duration: (length * 10).rounded() / 10) }
                        }.accessibilityLabel("Transition length")
                        Text(String(format: "%.1f s", length)).font(.system(size: 10, design: .monospaced)).frame(width: 36, alignment: .trailing)
                    }
                    Button { document.previewTransition() } label: { Label("Play this transition", systemImage: "play.fill").frame(maxWidth: .infinity) }
                    if document.transitionHardlyShows {
                        Label("These two parts carry straight on from each other, so this hardly shows. Cut a little out between them, or choose Push, Slide or Through black.",
                              systemImage: "info.circle")
                            .font(.system(size: 11)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    }
                    HStack {
                        Button("Remove") { document.setTransition(nil) }
                        Spacer()
                        if joins.count > 1 { Button("Use at every join") { document.setTransitionsEverywhere(transition.kind) } }
                    }
                }
                if document.timeline.transitions.count > 1 { Button("Remove all transitions") { document.setTransitionsEverywhere(nil) } }
            }
            StudioCard(title: "Start and end", symbol: "sunrise") {
                fade("Fade from black", value: document.sequence.fadeIn) { document.setPictureFade(in: $0) }
                fade("Fade to black", value: document.sequence.fadeOut) { document.setPictureFade(out: $0) }
            }
        }
        .disabled(!document.isLoaded)
        .onAppear { sync() }
        .onChange(of: document.activeTransition) { _ in sync() }
    }

    private func sync() { length = document.activeTransition?.duration ?? ClipTransition.standard }

    /// One place where two clips meet; the symbol of its transition, if it has one.
    private func joinChip(_ index: Int, _ join: Double) -> some View {
        let on = document.activeJoin == join
        let transition = document.timeline.transition(at: join)
        return Button {
            document.selectedJoin = join
            document.pause()
            document.seek(toSource: max(0, join - 0.3))
        } label: {
            HStack(spacing: 3) {
                Text("\(index + 1)→\(index + 2)").font(.system(size: 11, weight: on ? .bold : .regular))
                if let transition { Image(systemName: transition.kind.symbol).font(.system(size: 9)) }
            }
            .frame(maxWidth: .infinity, minHeight: 28)
            .background(RoundedRectangle(cornerRadius: 6).fill(on ? Color(Theme.accent).opacity(0.18) : Color.primary.opacity(0.06)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(transition.map { "Between clip \(index + 1) and \(index + 2): \($0.kind.title)" } ?? "Between clip \(index + 1) and \(index + 2)")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func tile(_ kind: TransitionKind) -> some View {
        let on = document.activeTransition?.kind == kind
        // Not a Button: a button keeps the mouse to itself, and the tile could not be dragged.
        return VStack(spacing: 4) {
                Image(systemName: kind.symbol).font(.system(size: 16)).frame(height: 20)
                Text(kind.title).font(.system(size: 10, weight: on ? .bold : .regular)).lineLimit(1).minimumScaleFactor(0.8)
        }
            .frame(maxWidth: .infinity, minHeight: 48)
            .foregroundStyle(on ? Color(Theme.accent) : Color(Theme.textPrimary))
            .background(RoundedRectangle(cornerRadius: 6).fill(on ? Color(Theme.accent).opacity(0.14) : Color.primary.opacity(0.06)))
            .contentShape(Rectangle())
        .onTapGesture { document.setTransition(kind) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { document.setTransition(kind) }
        .onDrag { NSItemProvider(object: TransitionDrag.text(kind) as NSString) }
    }

    private func fade(_ title: String, value: Double, set: @escaping (Double) -> Void) -> some View {
        Picker(title, selection: Binding(get: { value }, set: set)) {
            ForEach(Array(Set([0, 0.5, 1, 2, 3, value])).sorted(), id: \.self) { Text($0 == 0 ? "None" : String(format: "%g s", $0)).tag($0) }
        }.font(.system(size: 12))
    }
}
