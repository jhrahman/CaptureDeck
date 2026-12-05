import AppKit
import DesignSystem
import StudioEngine
import SwiftUI

/// The timeline: a ruler, the video as a strip of pictures with its clips, what was cut out, the trim handles, the speed lane and the playhead.
/// It shows the ORIGINAL video's length, so a cut stays visible (and can be put back) instead of disappearing.
struct StudioTimelineView: View {
    @ObservedObject var document: StudioDocument

    private let inset: CGFloat = 16
    private let rulerHeight: CGFloat = 24
    private let laneHeight: CGFloat = 68
    private let speedHeight: CGFloat = 22

    private enum Drag { case none, scrub, trimStart, trimEnd, restore(Double) }
    @State private var drag = Drag.none
    @State private var dragStart = CGPoint.zero
    @State private var trimPreview: TimeSpan?

    private var duration: Double { max(0.001, document.timeline.sourceDuration) }
    private func x(_ time: Double, _ width: CGFloat) -> CGFloat { inset + CGFloat(min(max(time, 0), duration) / duration) * (width - 2 * inset) }
    private func time(_ x: CGFloat, _ width: CGFloat) -> Double { min(max(0, Double((x - inset) / max(1, width - 2 * inset))) * duration, duration) }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .topLeading) {
                if document.isLoaded {
                    ruler(width)
                    lane(width).offset(y: rulerHeight)
                    speeds(width).offset(y: rulerHeight + laneHeight + 6)
                    playhead(width)
                } else {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(Theme.raisedPanel).opacity(0.45))
                        .frame(width: width - 2 * inset, height: laneHeight).offset(x: inset, y: rulerHeight)
                    Text(document.phase == .loading ? "Opening…" : "Your video's timeline appears here")
                        .font(.system(size: 12)).foregroundColor(Color(Theme.textSecondary))
                        .frame(width: width, height: laneHeight).offset(y: rulerHeight)
                }
            }
            .frame(width: width, height: proxy.size.height, alignment: .topLeading)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { handleChange($0, width) }.onEnded { handleEnd($0, width) })
            .opacity(document.isLoaded ? 1 : 0.45)
            .allowsHitTesting(document.isLoaded)
        }
        .frame(height: rulerHeight + laneHeight + 6 + speedHeight + 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Timeline")
        .accessibilityValue("Playhead at \(Timecode.text(document.playhead)) of \(Timecode.text(document.timeline.sourceDuration))")
    }

    // MARK: Ruler

    private func ruler(_ width: CGFloat) -> some View {
        Canvas { context, size in
            let steps: [Double] = [0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 1800]
            let perSecond = Double(width - 2 * inset) / duration
            let step = steps.first { $0 * perSecond >= 72 } ?? 3600
            var t = 0.0
            while t <= duration + 0.0001 {
                let px = x(t, width)
                var tick = Path()
                tick.move(to: CGPoint(x: px, y: size.height - 8)); tick.addLine(to: CGPoint(x: px, y: size.height))
                context.stroke(tick, with: .color(Color(Theme.textSecondary).opacity(0.7)), lineWidth: 1)
                context.draw(Text(step < 1 ? Timecode.tenths(t) : Timecode.text(t)).font(.system(size: 10, design: .monospaced)).foregroundColor(Color(Theme.textSecondary)),
                             at: CGPoint(x: px + 3, y: size.height - 15), anchor: .leading)
                t += step
            }
        }
        .frame(width: width, height: rulerHeight)
    }

    // MARK: The video lane

    private func lane(_ width: CGFloat) -> some View {
        let laneWidth = width - 2 * inset
        let trim = trimPreview ?? document.timeline.trim
        return ZStack(alignment: .topLeading) {
            // Pictures from the video, left to right.
            HStack(spacing: 0) {
                ForEach(Array(document.thumbnails.enumerated()), id: \.offset) { _, image in
                    Image(nsImage: image).resizable().scaledToFill()
                        .frame(width: laneWidth / 36, height: laneHeight).clipped()
                }
                Spacer(minLength: 0)
            }
            .frame(width: laneWidth, height: laneHeight, alignment: .leading)
            .background(Color(Theme.raisedPanel))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .offset(x: inset)

            // Clips: an outline each, the picked one highlighted.
            ForEach(document.timeline.clips, id: \.self) { clip in
                let selected = document.selectedClip == clip
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(selected ? Color(Theme.accent) : Color.white.opacity(0.35), lineWidth: selected ? 2.5 : 1)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(selected ? Color(Theme.accent).opacity(0.14) : .clear))
                    .frame(width: max(2, x(clip.end, width) - x(clip.start, width)), height: laneHeight)
                    .offset(x: x(clip.start, width))
            }

            // Cut out: hatched, with a way back.
            ForEach(document.timeline.cuts, id: \.self) { cut in
                let w = max(2, x(cut.end, width) - x(cut.start, width))
                Canvas { context, size in
                    context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black.opacity(0.72)))
                    var lines = Path()
                    var offset: CGFloat = -size.height
                    while offset < size.width { lines.move(to: CGPoint(x: offset, y: size.height)); lines.addLine(to: CGPoint(x: offset + size.height, y: 0)); offset += 9 }
                    context.stroke(lines, with: .color(.white.opacity(0.18)), lineWidth: 1)
                }
                .frame(width: w, height: laneHeight)
                .overlay { if w > 30 { Image(systemName: "arrow.uturn.backward.circle.fill").foregroundStyle(.white.opacity(0.85)).font(.system(size: 15)) } }
                .offset(x: x(cut.start, width))
                .help("Cut out. Click to put it back.")
            }

            // Outside the trim.
            Color.black.opacity(0.62).frame(width: max(0, x(trim.start, width) - inset), height: laneHeight).offset(x: inset)
            Color.black.opacity(0.62).frame(width: max(0, x(duration, width) - x(trim.end, width)), height: laneHeight).offset(x: x(trim.end, width))
            trimHandle.offset(x: x(trim.start, width) - 4)
            trimHandle.offset(x: x(trim.end, width) - 4)
        }
        .frame(width: width, height: laneHeight, alignment: .topLeading)
    }

    private var trimHandle: some View {
        RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Color(red: 1, green: 0.8, blue: 0.2))
            .frame(width: 8, height: laneHeight + 4).offset(y: -2)
            .overlay(Capsule().fill(.black.opacity(0.5)).frame(width: 2, height: 16))
            .help("Drag to trim")
    }

    // MARK: Speed lane

    private func speeds(_ width: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color(Theme.raisedPanel).opacity(0.5))
                .frame(width: width - 2 * inset, height: speedHeight).offset(x: inset)
            ForEach(document.timeline.speeds) { segment in
                let w = max(14, x(segment.span.end, width) - x(segment.span.start, width))
                Text(speedText(segment.factor)).font(.system(size: 10, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                    .frame(width: w, height: speedHeight - 4)
                    .background(Capsule().fill(segment.factor > 1 ? Color(red: 0.2, green: 0.62, blue: 0.4) : Color(red: 0.25, green: 0.5, blue: 0.85)))
                    .offset(x: x(segment.span.start, width), y: 2)
            }
        }
        .frame(width: width, height: speedHeight, alignment: .topLeading)
    }

    private func speedText(_ factor: Double) -> String {
        factor == factor.rounded() ? "\(Int(factor))×" : String(format: "%g×", factor)
    }

    // MARK: Playhead

    private func playhead(_ width: CGFloat) -> some View {
        let px = x(document.playhead, width)
        return ZStack(alignment: .top) {
            Rectangle().fill(Color(Theme.accent)).frame(width: 2, height: rulerHeight + laneHeight + 6 + speedHeight + 4).offset(y: 4)
            Triangle().fill(Color(Theme.accent)).frame(width: 12, height: 9)
        }
        .frame(width: 12).offset(x: px - 6).allowsHitTesting(false)
    }

    private struct Triangle: Shape {
        func path(in rect: CGRect) -> Path {
            var p = Path()
            p.move(to: CGPoint(x: rect.minX, y: rect.minY)); p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY)); p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY)); p.closeSubpath()
            return p
        }
    }

    // MARK: Touch

    private func inLane(_ y: CGFloat) -> Bool { y >= rulerHeight && y <= rulerHeight + laneHeight }

    private func handleChange(_ value: DragGesture.Value, _ width: CGFloat) {
        let point = value.location
        if value.translation == .zero, case .none = drag {
            dragStart = value.startLocation
            let trim = document.timeline.trim
            if inLane(value.startLocation.y), abs(value.startLocation.x - x(trim.start, width)) < 9 {
                drag = .trimStart
            } else if inLane(value.startLocation.y), abs(value.startLocation.x - x(trim.end, width)) < 9 {
                drag = .trimEnd
            } else if inLane(value.startLocation.y), let cut = document.timeline.cuts.first(where: { $0.contains(time(value.startLocation.x, width)) }) {
                drag = .restore((cut.start + cut.end) / 2)
            } else {
                drag = .scrub
                document.pause()
                if inLane(value.startLocation.y) { document.selectedClip = document.timeline.clip(at: time(value.startLocation.x, width)) }
                document.seek(toSource: time(value.startLocation.x, width))
            }
        }
        switch drag {
        case .scrub: document.seek(toSource: time(point.x, width))
        case .trimStart: trimPreview = TimeSpan(min(time(point.x, width), (trimPreview ?? document.timeline.trim).end - EditTimeline.minimumPiece), (trimPreview ?? document.timeline.trim).end)
        case .trimEnd: trimPreview = TimeSpan((trimPreview ?? document.timeline.trim).start, max(time(point.x, width), (trimPreview ?? document.timeline.trim).start + EditTimeline.minimumPiece))
        case .restore, .none: break
        }
    }

    private func handleEnd(_ value: DragGesture.Value, _ width: CGFloat) {
        defer { drag = .none; trimPreview = nil }
        switch drag {
        case .trimStart, .trimEnd:
            if let trimPreview { document.setTrim(start: trimPreview.start, end: trimPreview.end) }
        case .restore(let inside):
            if hypot(value.translation.width, value.translation.height) < 4 { document.restoreCut(at: inside) }
        case .scrub, .none: break
        }
    }
}

enum Timecode {
    /// `0:07` or `1:02:03`, with tenths below a minute: `0:07.4`.
    static func text(_ seconds: Double) -> String {
        let total = max(0, seconds)
        let whole = Int(total)
        let h = whole / 3600, m = (whole % 3600) / 60, s = whole % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }

    /// `0:07.5`, for rulers whose ticks are less than a second apart.
    static func tenths(_ seconds: Double) -> String {
        let total = max(0, seconds)
        let m = Int(total) / 60
        return String(format: "%d:%04.1f", m, total - Double(m * 60))
    }

    static func precise(_ seconds: Double) -> String {
        let total = max(0, seconds)
        let m = Int(total) / 60
        return String(format: "%d:%05.2f", m, total - Double(m * 60))
    }
}
