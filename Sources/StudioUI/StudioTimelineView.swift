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

    private enum Drag { case none, scrub, trimStart, trimEnd, restore(Double), pan(Double) }
    @State private var drag = Drag.none
    @State private var dragStart = CGPoint.zero
    @State private var trimPreview: TimeSpan?

    private var duration: Double { max(0.001, document.timeline.sourceDuration) }
    /// What is in view: all of the video, or the part the user zoomed to.
    private var view: TimeSpan { let v = document.visibleSpan; return v.duration > 0 ? v : TimeSpan(0, duration) }
    private func x(_ time: Double, _ width: CGFloat) -> CGFloat {
        let v = view
        return inset + CGFloat((min(max(time, 0), duration) - v.start) / v.duration) * (width - 2 * inset)
    }
    private func time(_ x: CGFloat, _ width: CGFloat) -> Double {
        let v = view
        return min(max(v.start + Double((x - inset) / max(1, width - 2 * inset)) * v.duration, 0), duration)
    }

    // The rows under the video: speed changes and held pictures, then zooms, then labels and captions (only the rows that have something).
    private let rowHeight: CGFloat = 16
    private var hasZooms: Bool { !document.zoomTrack.isEmpty }
    private var hasLabels: Bool { !document.annotations.isEmpty || (document.showsCaptions && !document.captions.isEmpty) }
    private var extraRows: Int { (hasZooms ? 1 : 0) + (hasLabels ? 1 : 0) }
    @State private var guide: Double?
    @State private var magnifyBase: Double?

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .topLeading) {
                if document.isLoaded {
                    ruler(width)
                    lane(width).offset(y: rulerHeight)
                    speeds(width).offset(y: rulerHeight + laneHeight + 6)
                    extras(width).offset(y: rulerHeight + laneHeight + 6 + speedHeight + 4)
                    if let guide { snapGuide(guide, width) }
                    zoomControls(width)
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
            .simultaneousGesture(MagnificationGesture().onChanged { value in
                let base = magnifyBase ?? document.timelineZoom
                magnifyBase = base
                document.zoomTimeline(by: base * Double(value) / document.timelineZoom, around: document.playhead)
            }.onEnded { _ in magnifyBase = nil })
            .opacity(document.isLoaded ? 1 : 0.45)
            .allowsHitTesting(document.isLoaded)
        }
        .frame(height: rulerHeight + laneHeight + 6 + speedHeight + 12 + CGFloat(extraRows) * (rowHeight + 2))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Timeline")
        .accessibilityValue("Playhead at \(Timecode.text(document.playhead)) of \(Timecode.text(document.timeline.sourceDuration))")
    }

    // MARK: Ruler

    private func ruler(_ width: CGFloat) -> some View {
        Canvas { context, size in
            let steps: [Double] = [0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 1800]
            let perSecond = Double(width - 2 * inset) / view.duration
            let step = steps.first { $0 * perSecond >= 72 } ?? 3600
            var t = (view.start / step).rounded(.down) * step
            while t <= min(duration, view.end) + 0.0001 {
                defer { t += step }
                guard t >= view.start - 0.0001 else { continue }
                let px = x(t, width)
                var tick = Path()
                tick.move(to: CGPoint(x: px, y: size.height - 8)); tick.addLine(to: CGPoint(x: px, y: size.height))
                context.stroke(tick, with: .color(Color(Theme.textSecondary).opacity(0.7)), lineWidth: 1)
                if px > size.width - inset - 120 { continue }                       // the zoom buttons live in this corner
                context.draw(Text(step < 1 ? Timecode.tenths(t) : Timecode.text(t)).font(.system(size: 10, design: .monospaced)).foregroundColor(Color(Theme.textSecondary)),
                             at: CGPoint(x: px + 3, y: size.height - 15), anchor: .leading)
            }
        }
        .frame(width: width, height: rulerHeight)
        .overlay(alignment: .topLeading) {
            ForEach(Array(document.markers.enumerated()), id: \.offset) { _, time in
                if time >= view.start, time <= view.end {
                    Image(systemName: "flag.fill").font(.system(size: 9)).foregroundStyle(Color.orange)
                        .offset(x: x(time, width) - 3, y: 2).help("A marker you added while recording ([ and ] jump between them)")
                }
            }
        }
    }

    // MARK: The video lane

    private func lane(_ width: CGFloat) -> some View {
        let laneWidth = width - 2 * inset
        let trim = trimPreview ?? document.timeline.trim
        return ZStack(alignment: .topLeading) {
            // Pictures from the video, left to right.
            ZStack(alignment: .topLeading) {
                ForEach(Array(document.thumbnails.enumerated()), id: \.offset) { index, image in
                    let start = duration * Double(index) / 36, end = duration * Double(index + 1) / 36
                    if end >= view.start, start <= view.end {                       // only the pictures in view
                        Image(nsImage: image).resizable().scaledToFill()
                            .frame(width: max(1, x(end, width) - x(start, width)), height: laneHeight).clipped()
                            .offset(x: x(start, width) - inset)
                    }
                }
                waveformBars(laneWidth)
            }
            .frame(width: laneWidth, height: laneHeight, alignment: .topLeading)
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
        .mask(alignment: .topLeading) { Rectangle().frame(width: laneWidth + 8, height: laneHeight + 4).offset(x: inset - 4, y: -2) }
    }

    /// The loudness along the video, drawn along the bottom of the lane.
    private func waveformBars(_ laneWidth: CGFloat) -> some View {
        Canvas { context, size in
            let bars = document.waveform
            guard !bars.isEmpty else { return }
            let v = view
            let first = max(0, Int((v.start / duration) * Double(bars.count)) - 1), last = min(bars.count - 1, Int((v.end / duration) * Double(bars.count)) + 1)
            guard first <= last else { return }
            let perBar = max(1, size.width * CGFloat(duration / Double(bars.count) / v.duration))
            var path = Path()
            for index in first...last {
                let t = duration * (Double(index) + 0.5) / Double(bars.count)
                let px = CGFloat((t - v.start) / v.duration) * size.width
                let h = max(1, CGFloat(bars[index]) * size.height * 0.42)
                path.addRect(CGRect(x: px - perBar / 2, y: size.height - h - 2, width: max(1, perBar - 0.5), height: h))
            }
            context.fill(path, with: .color(.white.opacity(0.6)))
            context.fill(path, with: .color(.black.opacity(0.0)))
        }
        .frame(width: laneWidth, height: laneHeight)
        .allowsHitTesting(false)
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
            ForEach(document.timeline.freezes) { freeze in
                Label(String(format: "%g s", freeze.duration), systemImage: "snowflake").labelStyle(.titleAndIcon)
                    .font(.system(size: 10, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                    .frame(width: 46, height: speedHeight - 4)
                    .background(Capsule().fill(Color(red: 0.2, green: 0.55, blue: 0.7)))
                    .offset(x: min(x(freeze.at, width), width - inset - 46), y: 2)
                    .opacity(freeze.at >= view.start && freeze.at <= view.end ? 1 : 0)
                    .help("A held picture. Press F on it, or Unfreeze, to remove it.")
            }
        }
        .frame(width: width, height: speedHeight, alignment: .topLeading)
    }

    // MARK: Zooms, labels and captions

    private func extras(_ width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if hasZooms {
                chips(width, tint: Color(Theme.accent), symbol: "plus.magnifyingglass",
                      spans: document.zoomTrack.segments.map { ($0.span, String(format: "%g×", $0.scale)) })
            }
            if hasLabels {
                chips(width, tint: Color(red: 0.85, green: 0.65, blue: 0.1), symbol: "text.bubble",
                      spans: document.annotations.map { ($0.span, $0.kind == .text ? $0.text : "Box") } +
                             (document.showsCaptions ? document.captions.map { ($0.span, $0.text) } : []))
            }
        }
        .frame(width: width, alignment: .topLeading)
    }

    private func chips(_ width: CGFloat, tint: Color, symbol: String, spans: [(TimeSpan, String)]) -> some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color(Theme.raisedPanel).opacity(0.35))
                .frame(width: width - 2 * inset, height: rowHeight).offset(x: inset)
            ForEach(Array(spans.enumerated()), id: \.offset) { _, item in
                if item.0.end >= view.start, item.0.start <= view.end {
                    let left = max(x(item.0.start, width), inset), right = min(x(item.0.end, width), width - inset)
                    Text(item.1).font(.system(size: 9, weight: .medium)).foregroundStyle(.white).lineLimit(1).padding(.horizontal, 4)
                        .frame(width: max(6, right - left), height: rowHeight - 2, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 3, style: .continuous).fill(tint.opacity(0.85)))
                        .clipped().offset(x: left, y: 1)
                }
            }
        }
        .frame(width: width, height: rowHeight, alignment: .topLeading)
    }

    private func snapGuide(_ time: Double, _ width: CGFloat) -> some View {
        Rectangle().fill(Color.white.opacity(0.85)).frame(width: 1, height: rulerHeight + laneHeight + 6).offset(x: x(time, width), y: 4)
            .allowsHitTesting(false)
    }

    /// Zoom in and out, and back to the whole video. Pinch or these buttons; drag the ruler to move along when zoomed in.
    private func zoomControls(_ width: CGFloat) -> some View {
        HStack(spacing: 2) {
            if document.timelineZoom > 1 {
                Text(String(format: "%.1f×", document.timelineZoom)).font(.system(size: 10, design: .monospaced)).foregroundStyle(Color(Theme.textSecondary))
                Button { document.fitTimeline() } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }.help("Show the whole video")
            }
            Button { document.zoomTimeline(by: 0.5) } label: { Image(systemName: "minus.magnifyingglass") }
                .disabled(document.timelineZoom <= 1).help("Zoom the timeline out")
            Button { document.zoomTimeline(by: 2) } label: { Image(systemName: "plus.magnifyingglass") }
                .disabled(document.timelineZoom >= StudioDocument.maximumTimelineZoom).help("Zoom the timeline in")
        }
        .buttonStyle(.plain).foregroundStyle(Color(Theme.textSecondary)).font(.system(size: 12))
        .frame(width: width - 2 * inset - 4, height: rulerHeight - 4, alignment: .trailing).offset(x: inset, y: 0)
    }

    /// `time` pulled onto a nearby edge (a cut, a split, the ends, a held picture, the playhead) when it is within a few pixels.
    private func snapped(_ time: Double, _ width: CGFloat, includingPlayhead: Bool = true, excluding: Double? = nil) -> (time: Double, guide: Double?) {
        let t = document.timeline
        var edges: [Double] = [0, duration, t.trim.start, t.trim.end] + t.splits + t.cuts.flatMap { [$0.start, $0.end] }
            + t.speeds.flatMap { [$0.span.start, $0.span.end] } + t.freezes.map(\.at)
            + document.zoomTrack.segments.flatMap { [$0.span.start, $0.span.end] }
        if includingPlayhead { edges.append(document.playhead) }
        let reach = Double(7) * view.duration / Double(max(1, width - 2 * inset))
        guard let near = edges.filter({ $0 != excluding }).min(by: { abs($0 - time) < abs($1 - time) }), abs(near - time) <= reach else { return (time, nil) }
        return (near, near)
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
            if value.startLocation.y < rulerHeight, document.timelineZoom > 1 {
                drag = .pan(view.start)                                         // drag the ruler to move along a zoomed timeline
            } else if inLane(value.startLocation.y), abs(value.startLocation.x - x(trim.start, width)) < 9 {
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
        case .scrub:
            let near = snapped(time(point.x, width), width, includingPlayhead: false)
            guide = near.guide
            document.seek(toSource: near.time)
        case .trimStart:
            let near = snapped(time(point.x, width), width, excluding: document.timeline.trim.start)
            guide = near.guide
            trimPreview = TimeSpan(min(near.time, (trimPreview ?? document.timeline.trim).end - EditTimeline.minimumPiece), (trimPreview ?? document.timeline.trim).end)
        case .trimEnd:
            let near = snapped(time(point.x, width), width, excluding: document.timeline.trim.end)
            guide = near.guide
            trimPreview = TimeSpan((trimPreview ?? document.timeline.trim).start, max(near.time, (trimPreview ?? document.timeline.trim).start + EditTimeline.minimumPiece))
        case .pan(let origin):
            document.panTimeline(to: origin - Double(value.translation.width) / Double(max(1, width - 2 * inset)) * view.duration)
        case .restore, .none: break
        }
    }

    private func handleEnd(_ value: DragGesture.Value, _ width: CGFloat) {
        defer { drag = .none; trimPreview = nil; guide = nil }
        switch drag {
        case .trimStart, .trimEnd:
            if let trimPreview { document.setTrim(start: trimPreview.start, end: trimPreview.end) }
        case .restore(let inside):
            if hypot(value.translation.width, value.translation.height) < 4 { document.restoreCut(at: inside) }
        case .scrub, .pan, .none: break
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
