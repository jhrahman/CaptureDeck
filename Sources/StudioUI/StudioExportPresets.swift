import DesignSystem
import RecordingEngine
import StudioEngine
import SwiftUI

/// A ready choice of format, size and quality, named for where the video is going.
struct ExportPreset: Identifiable, Equatable {
    var id: String { name }
    let name: String
    let symbol: String
    let format: ExportFormat
    let scale: StudioScale
    let quality: StudioQuality
    /// The shape that place wants, if it wants one.
    var shape: CanvasSpec? = nil

    static let all: [ExportPreset] = [
        ExportPreset(name: "Best quality", symbol: "star", format: .mp4, scale: .original, quality: .original),
        ExportPreset(name: "YouTube", symbol: "play.rectangle", format: .mp4, scale: .p1080, quality: .original, shape: CanvasSpec(name: "YouTube", width: 1920, height: 1080)),
        ExportPreset(name: "Reels / TikTok", symbol: "iphone", format: .mp4, scale: .p1080, quality: .original, shape: CanvasSpec(name: "Instagram Reel", width: 1080, height: 1920)),
        ExportPreset(name: "Instagram", symbol: "square", format: .mp4, scale: .p1080, quality: .original, shape: CanvasSpec(name: "Instagram Portrait", width: 1080, height: 1350)),
        ExportPreset(name: "LinkedIn", symbol: "briefcase", format: .mp4, scale: .p1080, quality: .original, shape: CanvasSpec(name: "LinkedIn Square", width: 1080, height: 1080)),
        ExportPreset(name: "X", symbol: "bubble.left", format: .mp4, scale: .p720, quality: .original, shape: CanvasSpec(name: "X", width: 1280, height: 720)),
        ExportPreset(name: "Small file", symbol: "envelope", format: .mp4, scale: .p720, quality: .smaller),
        ExportPreset(name: "GIF", symbol: "square.stack.3d.forward.dottedline", format: .gif, scale: .original, quality: .original),
    ]
}

extension StudioDocument {
    /// Sets the export choices for a destination. A size never makes the picture bigger than it is.
    func choose(_ preset: ExportPreset) {
        exportFormat = preset.format
        exportQuality = preset.quality
        exportScale = enlarges(preset.scale) ? .original : preset.scale
        chosenPreset = preset.name
    }

    /// Whether the finished picture has about the shape a place wants.
    func matchesShape(_ spec: CanvasSpec) -> Bool {
        let size = sequence.canvas?.size ?? videoSize
        guard size.height > 0 else { return true }
        return abs(size.width / size.height - spec.size.width / spec.size.height) < 0.02
    }
}

struct ExportPresetGrid: View {
    @ObservedObject var document: StudioDocument

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 2), spacing: 6) {
                ForEach(ExportPreset.all) { preset in
                    let on = document.chosenPreset == preset.name
                    Button { document.choose(preset) } label: {
                        Label(preset.name, systemImage: preset.symbol).font(.system(size: 11, weight: on ? .bold : .regular))
                            .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading).padding(.horizontal, 8)
                            .background(RoundedRectangle(cornerRadius: 6).fill(on ? Color(Theme.accent).opacity(0.18) : Color.primary.opacity(0.06)))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            if let preset = ExportPreset.all.first(where: { $0.name == document.chosenPreset }), let shape = preset.shape, !document.matchesShape(shape) {
                Text("\(preset.name) usually wants \(shape.width) × \(shape.height).").font(.system(size: 11)).foregroundStyle(Color(Theme.textSecondary))
                Button("Make the video that shape") { document.setCanvas(shape) }.controlSize(.small)
            }
        }
    }
}
