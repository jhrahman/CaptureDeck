import AppKit
import DesignSystem
import StudioEngine
import SwiftUI
import UniformTypeIdentifiers

/// The timeline: a ruler, the video as a strip of pictures with its clips, a lane for each of its sound tracks, a lane for music, and
/// rows for speed, zooms and labels. Names and mute buttons sit on the left, as in any video editor.
/// It shows the ORIGINAL video's length, so a cut stays visible (and can be put back) instead of disappearing.
struct StudioTimelineView: View {
    @ObservedObject var document: StudioDocument

    /// The column of track names, and the margin on the right.
    private let lead: CGFloat = 124
    private let trail: CGFloat = 16
    private let rulerHeight: CGFloat = 24
    private let laneHeight: CGFloat = 56
    private let soundHeight: CGFloat = 40
    private let speedHeight: CGFloat = 20
    private let rowHeight: CGFloat = 16
    private let gap: CGFloat = 4
    private let handleReach: CGFloat = 12

    private enum Drag {
        case none, ignored, scrub, trimStart, trimEnd, restore(Double), pan(Double)
        case volume(track: Int, clip: TimeSpan), fadeIn, fadeOut
        case musicMove(TimeSpan), musicStart(TimeSpan), musicEnd(TimeSpan)
        case clip(TimeSpan), edge(TimeSpan, start: Bool)
        /// A label or caption in the text lane: moved, or one end of it pulled.
        case text(UUID, TimeSpan, TextGrab)
    }
    private enum TextGrab { case move, start, end }
    /// Where the text being dragged would now be.
    @State private var textPreview: (id: UUID, span: TimeSpan)?
    /// Where the pointer is hovering, in seconds, for the time shown above it.
    @State private var hover: Double?
    @State private var drag = Drag.none
    @State private var trimPreview: TimeSpan?
    @State private var volumePreview: Double?
    @State private var fadePreview: Double?
    @State private var musicPreview: TimeSpan?
    @State private var guide: Double?
    /// Where a clip being dragged, or files held over the timeline, would land (seconds of the source).
    @State private var insertion: Double?
    /// Where the edge of a piece being dragged is now.
    @State private var edgePreview: Double?
    @State private var magnifyBase: Double?

    private var duration: Double { max(0.001, document.timeline.sourceDuration) }
    /// What is in view: all of the video, or the part the user zoomed to.
    private var view: TimeSpan { let v = document.visibleSpan; return v.duration > 0 ? v : TimeSpan(0, duration) }
    private func laneWidth(_ width: CGFloat) -> CGFloat { max(1, width - lead - trail) }
    private func x(_ time: Double, _ width: CGFloat) -> CGFloat {
        let v = view
        return lead + CGFloat((min(max(time, 0), duration) - v.start) / v.duration) * laneWidth(width)
    }
    private func time(_ x: CGFloat, _ width: CGFloat) -> Double {
        let v = view
        return min(max(v.start + Double((x - lead) / laneWidth(width)) * v.duration, 0), duration)
    }
    /// Where a moment of the edited video sits on the timeline.
    private func x(edited: Double, _ width: CGFloat) -> CGFloat { x(document.mapping.sourceTime(forEdited: edited), width) }

    // MARK: Rows

    private var hasSpeeds: Bool { !shownSpeeds.isEmpty || !document.timeline.freezes.isEmpty }
    private var hasZooms: Bool { !document.zoomTrack.isEmpty }
    private var hasLabels: Bool { !document.annotations.isEmpty || (document.showsCaptions && !document.captions.isEmpty) }
    // A speed on a part that is now cut out says nothing about the result, so it is not shown (putting the cut back shows it again).
    private var shownSpeeds: [SpeedSegment] {
        document.timeline.speeds.filter { segment in document.timeline.keptSpans.contains { $0.overlap(segment.span) != nil } }
    }

    private var speedTop: CGFloat { rulerHeight + laneHeight + gap }
    private var soundTop: CGFloat { speedTop + (hasSpeeds ? speedHeight + gap : 0) }
    private func soundTop(_ track: Int) -> CGFloat { soundTop + CGFloat(track) * (soundHeight + gap) }
    private var musicTop: CGFloat { soundTop(document.soundTrackCount) }
    private var extrasTop: CGFloat { musicTop + soundHeight + gap }
    private var height: CGFloat { extrasTop + CGFloat((hasZooms ? 1 : 0) + (hasLabels ? 1 : 0)) * (rowHeight + 2) + 4 }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .topLeading) {
                if document.isLoaded {
                    ruler(width)
                    lane(width).offset(y: rulerHeight)
                    if hasSpeeds { speeds(width).offset(y: speedTop) }
                    ForEach(0..<document.soundTrackCount, id: \.self) { track in soundLane(track, width).offset(y: soundTop(track)) }
                    musicLane(width).offset(y: musicTop)
                    extras(width).offset(y: extrasTop)
                    headers
                    if let guide { snapGuide(guide, width) }
                    if let hover, case .none = drag { hoverMark(hover, width) }
                    zoomControls(width)
                    playhead(width)
                    if let insertion { insertionMark(insertion, width) }
                    if let edgePreview { insertionMark(edgePreview, width) }
                    dragBubble(width)
                } else {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(Theme.raisedPanel).opacity(0.45))
                        .frame(width: width - 2 * trail, height: laneHeight).offset(x: trail, y: rulerHeight)
                    Text(document.phase == .loading ? "Opening" : "Your video's timeline appears here")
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
            .onContinuousHover { phase in hovering(phase, width); if case .none = drag { insertion = nil } }
            .onChange(of: document.timeline) { _ in insertion = nil }
            .onDrop(of: [.fileURL, .plainText], delegate: TimelineDrop(document: document, insertion: $insertion, time: { time($0, width) }))
            .opacity(document.isLoaded ? 1 : 0.45)
            .allowsHitTesting(document.isLoaded)
        }
        .frame(height: height)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Timeline")
        .accessibilityValue("Playhead at \(Timecode.text(document.playhead)) of \(Timecode.text(document.timeline.sourceDuration))")
    }

    // MARK: Track names

    private var headers: some View {
        ZStack(alignment: .topLeading) {
            header("Video", symbol: "film", height: laneHeight).offset(y: rulerHeight)
            if hasSpeeds { header("Speed", symbol: "gauge.with.needle", height: speedHeight).offset(y: speedTop) }
            ForEach(0..<document.soundTrackCount, id: \.self) { track in
                let mix = document.audio.mix(ofTrack: track)
                header(document.trackName(track), symbol: nil, height: soundHeight,
                       muted: mix.muted, toggle: { document.setTrackMuted(!mix.muted, track: track) })
                    .offset(y: soundTop(track))
            }
            if document.audio.musicPath != nil {
                header("Music", symbol: nil, height: soundHeight, muted: document.audio.musicMuted,
                       toggle: { document.setMusicMuted(!document.audio.musicMuted) })
                    .offset(y: musicTop)
            } else {
                header("Music", symbol: "music.note", height: soundHeight).offset(y: musicTop)
            }
            if hasZooms { header("Zoom", symbol: "plus.magnifyingglass", height: rowHeight).offset(y: extrasTop) }
            if hasLabels { header("Text", symbol: "text.bubble", height: rowHeight).offset(y: extrasTop + (hasZooms ? rowHeight + 2 : 0)) }
        }
    }

    private func header(_ title: String, symbol: String?, height: CGFloat, muted: Bool = false, toggle: (() -> Void)? = nil) -> some View {
        HStack(spacing: 6) {
            if let toggle {
                Button(action: toggle) {
                    Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill").font(.system(size: 11))
                        .foregroundStyle(muted ? Color.orange : Color(Theme.textPrimary))
                        .frame(width: 24, height: 22)
                        .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.1)))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(muted ? "Unmute \(title.lowercased())" : "Mute \(title.lowercased())")
                .accessibilityLabel(muted ? "Unmute \(title)" : "Mute \(title)")
            } else if let symbol {
                Image(systemName: symbol).font(.system(size: 10)).frame(width: 24)
            }
            Text(title).font(.system(size: height < 20 ? 9 : 11, weight: .medium)).lineLimit(1)
        }
        .foregroundStyle(Color(Theme.textSecondary))
        .padding(.leading, 10)
        .frame(width: lead - 8, height: height, alignment: .leading)
    }

    // MARK: Ruler

    private func ruler(_ width: CGFloat) -> some View {
        Canvas { context, size in
            let steps: [Double] = [0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 1800]
            let perSecond = Double(laneWidth(width)) / view.duration
            let step = steps.first { $0 * perSecond >= 72 } ?? 3600
            var t = (view.start / step).rounded(.down) * step
            while t <= min(duration, view.end) + 0.0001 {
                defer { t += step }
                guard t >= view.start - 0.0001 else { continue }
                let px = x(t, width)
                var tick = Path()
                tick.move(to: CGPoint(x: px, y: size.height - 8)); tick.addLine(to: CGPoint(x: px, y: size.height))
                context.stroke(tick, with: .color(Color(Theme.textSecondary).opacity(0.7)), lineWidth: 1)
                if px > size.width - trail - 120 { continue }                       // the zoom buttons live in this corner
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

    /// The parts of a lane that were cut out: hatched, with a way back.
    private func cutCovers(_ width: CGFloat, height: CGFloat, symbol: Bool) -> some View {
        ForEach(document.timeline.cuts, id: \.self) { cut in
            let w = max(2, x(cut.end, width) - x(cut.start, width))
            Canvas { context, size in
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black.opacity(0.72)))
                var lines = Path()
                var offset: CGFloat = -size.height
                while offset < size.width { lines.move(to: CGPoint(x: offset, y: size.height)); lines.addLine(to: CGPoint(x: offset + size.height, y: 0)); offset += 9 }
                context.stroke(lines, with: .color(.white.opacity(0.18)), lineWidth: 1)
            }
            .frame(width: w, height: height)
            .overlay { if symbol, w > 30 { Image(systemName: "arrow.uturn.backward.circle.fill").foregroundStyle(.white.opacity(0.85)).font(.system(size: 15)) } }
            .offset(x: x(cut.start, width))
            .help("Cut out. Click to put it back.")
        }
    }

    /// What is outside the trim, dimmed.
    private func trimCovers(_ width: CGFloat, height: CGFloat) -> some View {
        let trim = trimPreview ?? document.timeline.trim
        return ZStack(alignment: .topLeading) {
            Color.black.opacity(0.62).frame(width: max(0, x(trim.start, width) - lead), height: height).offset(x: lead)
            Color.black.opacity(0.62).frame(width: max(0, x(duration, width) - x(trim.end, width)), height: height).offset(x: x(trim.end, width))
        }
    }

    private func masked<Content: View>(_ width: CGFloat, height: CGFloat, @ViewBuilder _ content: () -> Content) -> some View {
        content()
            .frame(width: width, height: height, alignment: .topLeading)
            .mask(alignment: .topLeading) { Rectangle().frame(width: laneWidth(width) + 8, height: height + 4).offset(x: lead - 4, y: -2) }
    }

    private func lane(_ width: CGFloat) -> some View {
        let trim = trimPreview ?? document.timeline.trim
        return masked(width, height: laneHeight) {
            ZStack(alignment: .topLeading) {
                // Pictures from the video, left to right.
                filmstrip(laneWidth(width))
                    .frame(width: laneWidth(width), height: laneHeight, alignment: .topLeading)
                    .background(Color(Theme.raisedPanel))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .offset(x: lead)

                // Clips: an outline each, the picked one highlighted.
                ForEach(Array(document.timeline.clips.enumerated()), id: \.element) { index, clip in
                    // With only one clip there is nothing to tell apart, so picking it is not painted over the pictures.
                    let selected = document.selectedClip == clip && document.timeline.clips.count > 1
                    // Not picked, but under the playhead: this is what Delete and Speed will act on, so it is marked too.
                    let active = !selected && document.activeClip == clip && document.timeline.clips.count > 1
                    let w = max(2, x(clip.end, width) - x(clip.start, width))
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(selected || active ? Color(Theme.accent) : Color.white.opacity(0.6),
                                      style: StrokeStyle(lineWidth: selected ? 3 : (active ? 2 : 1), dash: active ? [6, 4] : []))
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(selected ? Color(Theme.accent).opacity(0.28) : .clear))
                        .overlay(alignment: .topLeading) {
                            if document.timeline.clips.count > 1, w > 34 {
                                let speed = document.timeline.speed(at: (clip.start + clip.end) / 2)
                                Text("\(index + 1)" + (abs(speed - 1) > 0.001 ? "  \(speedText(speed))" : ""))
                                    .font(.system(size: 10, weight: .bold)).foregroundStyle(.white).padding(.horizontal, 5).padding(.vertical, 2)
                                    .background(Capsule().fill(selected ? Color(Theme.accent) : Color.black.opacity(0.65)))
                                    .padding(4)
                            }
                        }
                        .frame(width: w, height: laneHeight)
                        .offset(x: x(clip.start, width))
                }

                if !document.isSingleSource { clipNames(width) }
                cutCovers(width, height: laneHeight, symbol: true)
                trimCovers(width, height: laneHeight)
                trimHandle.offset(x: x(trim.start, width) - 4)
                trimHandle.offset(x: x(trim.end, width) - 4)
                joinButtons(width)
            }
        }
    }

    /// A button where two clips meet: it shows the transition there, and picks the join.
    private func joinButtons(_ width: CGFloat) -> some View {
        ForEach(document.timeline.joins, id: \.self) { join in
            let transition = document.timeline.transition(at: join)
            let picked = document.panel == .transitions && document.activeJoin == join
            if transition != nil || document.panel == .transitions {
                Button { document.selectedJoin = join; document.panel = .transitions } label: {
                    Image(systemName: transition?.kind.symbol ?? "plus")
                        .font(.system(size: 9, weight: .bold)).foregroundStyle(transition != nil ? Color(Theme.textOnAccent) : .white)
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(transition != nil ? Color(Theme.accent) : Color.black.opacity(0.75)))
                        .overlay(Circle().strokeBorder(picked ? Color.white : .clear, lineWidth: 2))
                }
                .buttonStyle(.plain)
                .offset(x: x(join, width) - 10, y: (laneHeight - 20) / 2)
                .help(transition.map { "\($0.kind.title), \(String(format: "%.1f", $0.duration)) s" } ?? "Add a transition here")
                .accessibilityLabel(transition.map { "\($0.kind.title) transition" } ?? "Add a transition")
            }
        }
    }

    /// Which file each stretch comes from.
    private func clipNames(_ width: CGFloat) -> some View {
        ForEach(Array(zip(document.sequence.clips, document.sequence.offsets)), id: \.0.id) { clip, offset in
            let w = max(0, x(offset + clip.duration, width) - x(offset, width))
            if w > 56 {
                Text(clip.isMissing ? "Missing: \(clip.name)" : clip.name).font(.system(size: 9, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(.white).padding(.horizontal, 5).padding(.vertical, 2)
                    .background(Capsule().fill(clip.isMissing ? Color.orange : Color.black.opacity(0.65)))
                    .frame(maxWidth: w - 8, alignment: .leading)
                    .offset(x: x(offset, width) + 4, y: laneHeight - 19)
                    .allowsHitTesting(false)
            }
        }
    }

    private func insertionMark(_ moment: Double, _ width: CGFloat) -> some View {
        Capsule().fill(Color(Theme.accent)).frame(width: 4, height: laneHeight + 8).offset(x: x(moment, width) - 2, y: rulerHeight - 4)
            .shadow(color: .black.opacity(0.5), radius: 2).allowsHitTesting(false)
    }

    /// The edge of a piece nearest to `moment`: where something dropped there would go.
    private func nearestEdge(_ moment: Double) -> Double {
        let edges = document.timeline.clips.flatMap { [$0.start, $0.end] }
        return edges.min { abs($0 - moment) < abs($1 - moment) } ?? moment
    }

    /// Pictures from the video, each at its own shape, showing the nearest one taken to that moment.
    private func filmstrip(_ laneWidth: CGFloat) -> some View {
        let images = document.thumbnails
        // The pictures are of the files themselves, so they keep the files' shape whatever size the finished video is.
        let shape = images.first.map { $0.size.height > 0 ? $0.size.width / $0.size.height : 16.0 / 9 } ?? 16.0 / 9
        let tile = max(24, laneHeight * shape)
        return Canvas { context, size in
            guard !images.isEmpty else { return }
            let v = view
            var left: CGFloat = 0
            while left < size.width {
                defer { left += tile }
                let moment = v.start + Double(min(left + tile / 2, size.width) / size.width) * v.duration
                let index = min(images.count - 1, max(0, Int(moment / duration * 36)))
                context.draw(Image(nsImage: images[index]), in: CGRect(x: left, y: 0, width: tile, height: size.height))
                context.fill(Path(CGRect(x: left + tile - 1, y: 0, width: 1, height: size.height)), with: .color(.black.opacity(0.35)))
            }
        }
        .frame(width: laneWidth, height: laneHeight)
    }

    private var trimHandle: some View {
        RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Color(red: 1, green: 0.8, blue: 0.2))
            .frame(width: 8, height: laneHeight + 4).offset(y: -2)
            .overlay(Capsule().fill(.black.opacity(0.5)).frame(width: 2, height: 16))
            .help("Drag to trim")
    }

    // MARK: Sound lanes

    private let soundTint = Color(red: 0.25, green: 0.7, blue: 0.62)
    private let musicTint = Color(red: 0.6, green: 0.48, blue: 0.9)

    /// The volume line: silence at the bottom, as recorded in the middle, twice as loud at the top.
    private func lineY(_ volume: Double) -> CGFloat { 4 + CGFloat(1 - volume / StudioAudio.maximumVolume) * (soundHeight - 8) }
    private func volume(atLine y: CGFloat) -> Double {
        let value = Double(1 - (y - 4) / (soundHeight - 8)) * StudioAudio.maximumVolume
        if abs(value - 1) < 0.1 { return 1 }                                   // easy to put back
        if value < 0.08 { return 0 }
        return (StudioAudio.clamp(value) * 20).rounded() / 20
    }

    private var shownFadeIn: Double { if case .fadeIn = drag, let fadePreview { fadePreview } else { document.audio.fadeIn } }
    private var shownFadeOut: Double { if case .fadeOut = drag, let fadePreview { fadePreview } else { document.audio.fadeOut } }

    /// How loud a moment of the original is heard on one track, for drawing: its volume, its clip's volume and the fades.
    private func gain(track: Int, at source: Double) -> Double {
        let audio = document.audio, mix = audio.mix(ofTrack: track)
        if mix.muted { return 0 }
        var section = audio.sectionVolume(track: track, at: source)
        if case .volume(let dragged, let clip) = drag, dragged == track, clip.contains(source), let volumePreview { section = volumePreview }
        var value = audio.originalVolume * mix.volume * section
        let edited = document.mapping.editedTime(forSource: source), length = document.editedDuration
        let up = min(shownFadeIn, length / 2), down = min(shownFadeOut, length / 2)
        if up > 0, edited < up { value *= edited / up }
        if down > 0, edited > length - down { value *= max(0, (length - edited) / down) }
        return value
    }

    private func soundLane(_ track: Int, _ width: CGFloat) -> some View {
        let bars = document.trackWaveforms.indices.contains(track) ? document.trackWaveforms[track] : []
        let muted = document.audio.mix(ofTrack: track).muted
        return masked(width, height: soundHeight) {
            ZStack(alignment: .topLeading) {
                Canvas { context, size in
                    let v = view
                    context.fill(Path(roundedRect: CGRect(x: lead, y: 0, width: laneWidth(width), height: size.height), cornerRadius: 6),
                                 with: .color((muted ? Color.gray : soundTint).opacity(0.16)))
                    guard !bars.isEmpty else { return }
                    let first = max(0, Int(v.start / duration * Double(bars.count)) - 1), last = min(bars.count - 1, Int(v.end / duration * Double(bars.count)) + 1)
                    guard first <= last else { return }
                    let perBar = max(1, laneWidth(width) * CGFloat(duration / Double(bars.count) / v.duration))
                    var path = Path()
                    for index in first...last {
                        let t = duration * (Double(index) + 0.5) / Double(bars.count)
                        // The bars follow the loudness that will be heard; a muted track keeps its shape, in grey.
                        let heard = muted ? 1 : gain(track: track, at: t)
                        let h = max(1, CGFloat(bars[index]) * CGFloat(min(heard, 1.5)) * (size.height - 6) * 0.66)
                        path.addRect(CGRect(x: x(t, width) - perBar / 2, y: (size.height - h) / 2, width: max(1, perBar - 0.5), height: h))
                    }
                    context.fill(path, with: .color((muted ? Color.gray : soundTint).opacity(muted ? 0.45 : 0.9)))
                }
                .frame(width: width, height: soundHeight)

                if bars.isEmpty {
                    Text(document.readTracks.contains(track) ? "Silent" : "Reading the sound").font(.system(size: 10)).foregroundStyle(Color(Theme.textSecondary))
                        .frame(height: soundHeight).offset(x: lead + 8)
                }

                // Each clip with its volume line, which can be dragged up and down.
                ForEach(document.timeline.clips, id: \.self) { clip in
                    let picked = document.selectedClip == clip && (document.selectedTrack == nil || document.selectedTrack == track)
                    var volume = document.clipVolume(track: track, clip: clip)
                    if case .volume(let dragged, let moving) = drag, dragged == track, moving == clip, let volumePreview { volume = volumePreview }
                    let w = max(2, x(clip.end, width) - x(clip.start, width))
                    return ZStack(alignment: .topLeading) {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(picked && (document.selectedTrack == track || document.timeline.clips.count > 1) ? Color(Theme.accent) : Color.primary.opacity(0.18),
                                          lineWidth: picked && (document.selectedTrack == track || document.timeline.clips.count > 1) ? 2 : 1)
                        if !muted {
                            Rectangle().fill(volume == 1 ? Color.primary.opacity(0.4) : Color.orange)
                                .frame(width: w, height: volume == 1 ? 1 : 2).offset(y: lineY(volume))
                            if volume != 1, w > 46 {
                                Text("\(Int((volume * 100).rounded()))%").font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                                    .padding(.horizontal, 4).background(Capsule().fill(.black.opacity(0.7))).offset(x: 4, y: 2)
                            }
                        }
                    }
                    .frame(width: w, height: soundHeight, alignment: .topLeading)
                    .offset(x: x(clip.start, width))
                }

                cutCovers(width, height: soundHeight, symbol: false)
                trimCovers(width, height: soundHeight)
                if !muted { fadeMarks(width) }
            }
        }
        .help("Drag the line to change a clip's volume, and the dots to fade in or out. Click to pick the clip.")
    }

    private func fadeInX(_ width: CGFloat) -> CGFloat { x(edited: min(shownFadeIn, document.editedDuration / 2), width) }
    private func fadeOutX(_ width: CGFloat) -> CGFloat { x(edited: document.editedDuration - min(shownFadeOut, document.editedDuration / 2), width) }

    /// The two fades: a sloping line from each end, with a dot to drag.
    private func fadeMarks(_ width: CGFloat) -> some View {
        let start = x(edited: 0, width), end = x(edited: document.editedDuration, width)
        let up = fadeInX(width), down = fadeOutX(width)
        return ZStack(alignment: .topLeading) {
            Path { path in
                if shownFadeIn > 0 { path.move(to: CGPoint(x: start, y: soundHeight - 2)); path.addLine(to: CGPoint(x: up, y: 3)) }
                if shownFadeOut > 0 { path.move(to: CGPoint(x: down, y: 3)); path.addLine(to: CGPoint(x: end, y: soundHeight - 2)) }
            }
            .stroke(Color.primary.opacity(0.85), lineWidth: 1.5)
            Circle().fill(Color.white).overlay(Circle().strokeBorder(.black.opacity(0.6))).frame(width: 9, height: 9).offset(x: up - 4.5, y: 0)
            Circle().fill(Color.white).overlay(Circle().strokeBorder(.black.opacity(0.6))).frame(width: 9, height: 9).offset(x: down - 4.5, y: 0)
        }
        .allowsHitTesting(false)
    }

    // MARK: Music lane

    /// Where the music is drawn, in seconds of the edited video: as dragged, or as it is.
    private var shownMusic: TimeSpan? { musicPreview ?? document.musicSpan }

    private func musicLane(_ width: CGFloat) -> some View {
        masked(width, height: soundHeight) {
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color(Theme.raisedPanel).opacity(0.4))
                    .frame(width: laneWidth(width), height: soundHeight).offset(x: lead)
                if document.audio.musicPath == nil {
                    Button { StudioMusic.choose(for: document) } label: {
                        Label("Add music or voice-over", systemImage: "plus").font(.system(size: 11, weight: .medium))
                            .frame(width: laneWidth(width), height: soundHeight).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).foregroundStyle(Color(Theme.textSecondary)).offset(x: lead)
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                        .frame(width: laneWidth(width), height: soundHeight).offset(x: lead).allowsHitTesting(false), alignment: .topLeading)
                } else if let problem = document.musicProblem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill").font(.system(size: 10)).foregroundStyle(.orange).lineLimit(1)
                        .frame(height: soundHeight).offset(x: lead + 8)
                } else if let span = shownMusic {
                    musicBlock(span, width)
                } else {
                    Text("Reading the music").font(.system(size: 10)).foregroundStyle(Color(Theme.textSecondary)).frame(height: soundHeight).offset(x: lead + 8)
                }
                cutCovers(width, height: soundHeight, symbol: false).opacity(0.8).allowsHitTesting(false)
            }
        }
    }

    private func musicBlock(_ span: TimeSpan, _ width: CGFloat) -> some View {
        let left = x(edited: span.start, width), right = x(edited: span.end, width)
        let muted = document.audio.musicMuted
        let tint = muted ? Color.gray : musicTint
        let audio = document.audio, bars = document.musicWaveform, file = document.musicFileDuration
        // While the beginning is dragged, the file is skipped into by the same amount, as it will be when let go.
        var offset = audio.musicOffset
        if case .musicStart(let original) = drag { offset += span.start - original.start }
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6, style: .continuous).fill(tint.opacity(0.22))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(tint, lineWidth: 1.5))
                .frame(width: max(4, right - left), height: soundHeight).offset(x: left)
            Canvas { context, size in
                guard !bars.isEmpty, file > 0 else { return }
                var path = Path()
                var px = max(left, lead)
                while px < min(right, lead + laneWidth(width)) {
                    let source = time(px, width)
                    guard document.mapping.isKept(source: source) else { px += 2.5; continue }          // nothing plays in a part that was cut out
                    let edited = document.mapping.editedTime(forSource: source)
                    var position = offset + (edited - span.start)
                    if audio.musicLoops, position >= file { position = (position - file).truncatingRemainder(dividingBy: file) }
                    if position >= 0, position < file {
                        let level = bars[min(bars.count - 1, Int(position / file * Double(bars.count)))]
                        var heard = muted ? 1 : audio.musicVolume
                        let into = edited - span.start, left = span.end - edited
                        if !muted, audio.musicFadeIn > 0 { heard *= min(1, max(0, into / min(audio.musicFadeIn, span.duration / 2))) }
                        if !muted, audio.musicFadeOut > 0 { heard *= min(1, max(0, left / min(audio.musicFadeOut, span.duration / 2))) }
                        let h = max(1, CGFloat(level) * CGFloat(min(heard, 1.5)) * (size.height - 6) * 0.66)
                        path.addRect(CGRect(x: px, y: (size.height - h) / 2, width: 1.5, height: h))
                    }
                    px += 2.5
                }
                context.fill(path, with: .color(tint.opacity(0.95)))
            }
            .frame(width: width, height: soundHeight)
            Text(audio.musicURL?.deletingPathExtension().lastPathComponent ?? "Music").font(.system(size: 9, weight: .semibold)).foregroundStyle(.white)
                .lineLimit(1).truncationMode(.middle).padding(.horizontal, 5).background(Capsule().fill(.black.opacity(0.65)))
                .frame(maxWidth: max(0, right - left - 16), alignment: .leading).offset(x: left + 8, y: 2)
                .opacity(right - left > 50 ? 1 : 0)
            // Handles to trim it.
            Capsule().fill(Color.primary.opacity(0.9)).frame(width: 4, height: soundHeight - 14).offset(x: left + 2, y: 7)
            Capsule().fill(Color.primary.opacity(0.9)).frame(width: 4, height: soundHeight - 14).offset(x: right - 6, y: 7)
        }
        .help("Drag to move the music, or drag its ends to trim it")
    }

    // MARK: Speed lane

    private func speeds(_ width: CGFloat) -> some View {
        masked(width, height: speedHeight) {
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color(Theme.raisedPanel).opacity(0.5))
                    .frame(width: laneWidth(width), height: speedHeight).offset(x: lead)
                ForEach(shownSpeeds) { segment in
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
                        .offset(x: min(x(freeze.at, width), width - trail - 46), y: 2)
                        .opacity(freeze.at >= view.start && freeze.at <= view.end ? 1 : 0)
                        .help("A held picture. Press F on it, or Unfreeze, to remove it.")
                }
            }
        }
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
                      spans: textItems.map { item in (textPreview?.id == item.id ? textPreview!.span : item.span, item.title) })
            }
        }
        .frame(width: width, alignment: .topLeading)
    }

    /// Everything in the text lane.
    private var textItems: [(id: UUID, span: TimeSpan, title: String)] {
        document.annotations.map { ($0.id, $0.span, $0.kind == .text || $0.kind == .image ? $0.text : $0.kind.title) } +
            (document.showsCaptions ? document.captions.map { ($0.id, $0.span, $0.text) } : [])
    }

    private var textTop: CGFloat { extrasTop + (hasZooms ? rowHeight + 2 : 0) }

    private func chips(_ width: CGFloat, tint: Color, symbol: String, spans: [(TimeSpan, String)]) -> some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color(Theme.raisedPanel).opacity(0.35))
                .frame(width: laneWidth(width), height: rowHeight).offset(x: lead)
            ForEach(Array(spans.enumerated()), id: \.offset) { _, item in
                if item.0.end >= view.start, item.0.start <= view.end {
                    let left = max(x(item.0.start, width), lead), right = min(x(item.0.end, width), width - trail)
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
        Rectangle().fill(Color.primary.opacity(0.85)).frame(width: 1, height: height - 8).offset(x: x(time, width), y: 4)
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
        .frame(width: laneWidth(width) - 4, height: rulerHeight - 4, alignment: .trailing).offset(x: lead, y: 0)
    }

    /// `time` pulled onto a nearby edge (a cut, a split, the ends, a held picture, the playhead) when it is within a few pixels.
    private func snapped(_ time: Double, _ width: CGFloat, includingPlayhead: Bool = true, excluding: Double? = nil) -> (time: Double, guide: Double?) {
        let t = document.timeline
        var edges: [Double] = [0, duration, t.trim.start, t.trim.end] + t.splits + t.cuts.flatMap { [$0.start, $0.end] }
            + t.speeds.flatMap { [$0.span.start, $0.span.end] } + t.freezes.map(\.at)
            + document.zoomTrack.segments.flatMap { [$0.span.start, $0.span.end] }
        if includingPlayhead { edges.append(document.playhead) }
        let reach = Double(7) * view.duration / Double(laneWidth(width))
        guard let near = edges.filter({ $0 != excluding }).min(by: { abs($0 - time) < abs($1 - time) }), abs(near - time) <= reach else { return (time, nil) }
        return (near, near)
    }

    private func speedText(_ factor: Double) -> String {
        factor == factor.rounded() ? "\(Int(factor))×" : String(format: "%g×", factor)
    }

    // MARK: Hover and drag feedback

    private func inLane(_ y: CGFloat) -> Bool { y >= rulerHeight && y <= rulerHeight + laneHeight }
    private func soundTrack(at y: CGFloat) -> Int? { (0..<document.soundTrackCount).first { y >= soundTop($0) && y <= soundTop($0) + soundHeight } }
    private func inMusic(_ y: CGFloat) -> Bool { y >= musicTop && y <= musicTop + soundHeight }

    /// What a press at `point` would take hold of.
    private func target(_ point: CGPoint, _ width: CGFloat) -> Drag {
        if point.x < lead - 8 { return .ignored }                                           // the names
        let moment = time(point.x, width)
        if point.y < rulerHeight { return document.timelineZoom > 1 ? .pan(view.start) : .scrub }
        if inLane(point.y) {
            let trim = document.timeline.trim
            let toStart = abs(point.x - x(trim.start, width)), toEnd = abs(point.x - x(trim.end, width))
            if min(toStart, toEnd) < handleReach { return toStart <= toEnd ? .trimStart : .trimEnd }
            // The ends of the pieces inside the video: just left of a line is the end of one, just right the start of the next.
            if document.timeline.clips.count > 1 {
                for piece in document.timeline.clips {
                    let left = x(piece.start, width), right = x(piece.end, width)
                    guard right - left > 18 else { continue }
                    if point.x >= left, point.x - left < 6, piece.start > trim.start + 0.001 { return .edge(piece, start: true) }
                    if point.x <= right, right - point.x < 6, piece.end < trim.end - 0.001 { return .edge(piece, start: false) }
                }
            }
        }
        if let track = soundTrack(at: point.y), !document.audio.mix(ofTrack: track).muted {
            let y = point.y - soundTop(track)
            if y < 14, abs(point.x - fadeInX(width)) < 9 { return .fadeIn }
            if y < 14, abs(point.x - fadeOutX(width)) < 9 { return .fadeOut }
            if let clip = document.timeline.clip(at: moment), abs(y - lineY(document.clipVolume(track: track, clip: clip))) < 6 { return .volume(track: track, clip: clip) }
        }
        if inMusic(point.y), document.musicProblem == nil, let span = document.musicSpan {
            let left = x(edited: span.start, width), right = x(edited: span.end, width)
            if abs(point.x - left - 3) < 8 { return .musicStart(span) }
            if abs(point.x - right + 3) < 8 { return .musicEnd(span) }
            if point.x > left, point.x < right { return .musicMove(span) }
        }
        if hasLabels, point.y >= textTop, point.y < textTop + rowHeight + 2 {
            // Topmost first, as drawn.
            for item in textItems.reversed() {
                let left = x(item.span.start, width), right = x(item.span.end, width)
                guard point.x >= left - 3, point.x <= right + 3 else { continue }
                let grab: TextGrab = point.x - left < 7 ? .start : (right - point.x < 7 ? .end : .move)
                return .text(item.id, item.span, grab)
            }
        }
        if inLane(point.y) || soundTrack(at: point.y) != nil, let cut = document.timeline.cuts.first(where: { $0.contains(moment) }) {
            return .restore((cut.start + cut.end) / 2)
        }
        return .scrub
    }

    private func hovering(_ phase: HoverPhase, _ width: CGFloat) {
        switch phase {
        case .active(let point):
            document.pointerOverTimeline = true
            guard document.isLoaded, case .none = drag else { return }
            let found = target(point, width)
            switch found {
            case .trimStart, .trimEnd, .fadeIn, .fadeOut, .musicStart, .musicEnd, .edge: NSCursor.resizeLeftRight.set()
            case .volume: NSCursor.resizeUpDown.set()
            case .musicMove: NSCursor.openHand.set()
            case .text(_, _, let grab): if grab == .move { NSCursor.openHand.set() } else { NSCursor.resizeLeftRight.set() }
            case .restore: NSCursor.pointingHand.set()
            default: NSCursor.arrow.set()
            }
            if case .scrub = found { hover = time(point.x, width) } else { hover = nil }
        case .ended:
            document.pointerOverTimeline = false
            hover = nil
            NSCursor.arrow.set()
        }
    }

    private func bubble(_ text: String, atX position: CGFloat, y: CGFloat, _ width: CGFloat) -> some View {
        let wide = CGFloat(text.count) * 6.6 + 14
        return Text(text).font(.system(size: 10, weight: .semibold, design: .monospaced)).foregroundStyle(.white).lineLimit(1)
            .frame(width: wide, height: 17)
            .background(Capsule().fill(.black.opacity(0.88)))
            .offset(x: min(max(position - wide / 2, lead), width - trail - wide), y: y)
            .allowsHitTesting(false)
    }

    private func hoverMark(_ moment: Double, _ width: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(Color.primary.opacity(0.4)).frame(width: 1, height: extrasTop - rulerHeight - gap).offset(x: x(moment, width), y: rulerHeight)
            bubble(Timecode.precise(moment), atX: x(moment, width), y: 2, width)
        }
        .allowsHitTesting(false)
    }

    /// While something is dragged: what it will be when let go.
    @ViewBuilder private func dragBubble(_ width: CGFloat) -> some View {
        switch drag {
        case .trimStart, .trimEnd:
            if let preview = trimPreview {
                let start: Bool = { if case .trimStart = drag { true } else { false } }()
                let edge = start ? preview.start : preview.end
                bubble("\(start ? "Start" : "End") \(Timecode.precise(edge))   Length \(Timecode.precise(trimmedLength(preview)))", atX: x(edge, width), y: 2, width)
            }
        case .volume(_, let clip):
            if let volumePreview {
                bubble(volumePreview == 0 ? "Muted" : "Volume \(Int((volumePreview * 100).rounded()))%", atX: (x(clip.start, width) + x(clip.end, width)) / 2, y: 2, width)
            }
        case .fadeIn: if let fadePreview { bubble("Fade in \(String(format: "%.1f", fadePreview)) s", atX: fadeInX(width), y: 2, width) }
        case .fadeOut: if let fadePreview { bubble("Fade out \(String(format: "%.1f", fadePreview)) s", atX: fadeOutX(width), y: 2, width) }
        case .musicMove, .musicStart, .musicEnd:
            if let span = musicPreview { bubble("Music \(Timecode.precise(span.start)) to \(Timecode.precise(span.end))", atX: x(edited: span.start, width) + 80, y: 2, width) }
        default: EmptyView()
        }
    }

    private func trimmedLength(_ preview: TimeSpan) -> Double {
        var after = document.timeline
        after.setTrim(preview)
        return after.editedDuration
    }

    // MARK: Playhead

    private func playhead(_ width: CGFloat) -> some View {
        let px = x(document.playhead, width)
        return ZStack(alignment: .top) {
            Rectangle().fill(Color(Theme.accent)).frame(width: 2, height: height - 8).offset(y: 4)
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

    private func handleChange(_ value: DragGesture.Value, _ width: CGFloat) {
        let point = value.location
        // Decided from where the press began. A quick drag can arrive already moved, and must not be ignored.
        if case .none = drag {
            NSApp.keyWindow?.makeFirstResponder(nil)                     // a text field being typed in lets go, so the keys work again
            hover = nil
            let begin = value.startLocation, moment = time(begin.x, width)
            drag = target(begin, width)
            // Pressing a sound or music lane shows its controls, as picking something in an editor does.
            if case .ignored = drag {} else if soundTrack(at: begin.y) != nil || inMusic(begin.y) { document.soundPicks += 1 }
            switch drag {
            case .scrub:
                document.pause()
                if inLane(begin.y) {
                    document.selectedClip = document.timeline.clip(at: moment); document.selectedTrack = nil
                } else if let track = soundTrack(at: begin.y) {
                    document.selectedClip = document.timeline.clip(at: moment); document.selectedTrack = track
                } else if let picked = document.selectedClip, !picked.contains(moment) {
                    document.selectedClip = nil; document.selectedTrack = nil
                }
                document.seek(toSource: moment)
            case .volume(let track, let clip):
                document.selectedClip = clip; document.selectedTrack = track
            case .trimStart, .trimEnd:
                document.pause()
            default: break
            }
        }
        let moved = abs(value.translation.width) + abs(value.translation.height) > 2
        // How far along the edited video the pointer has travelled since the press.
        var travelled: Double { document.mapping.editedTime(forSource: time(point.x, width)) - document.mapping.editedTime(forSource: time(value.startLocation.x, width)) }
        // Dragging a clip along the video lane, when there is more than one, moves it; the ruler still scrubs.
        if case .scrub = drag, inLane(value.startLocation.y), document.timeline.clips.count > 1, abs(value.translation.width) > 6,
           let piece = document.timeline.clip(at: time(value.startLocation.x, width)) {
            drag = .clip(piece)
            guide = nil
            document.selectedClip = piece
        }
        switch drag {
        case .text(let id, let span, let grab):
            if moved {
                let shift = time(point.x, width) - time(value.startLocation.x, width)
                var next = span
                switch grab {
                case .move:
                    let start = min(max(0, span.start + shift), duration - span.duration)
                    next = TimeSpan(start, start + span.duration)
                case .start: next = TimeSpan(min(max(0, span.start + shift), span.end - 0.2), span.end)
                case .end: next = TimeSpan(span.start, max(min(duration, span.end + shift), span.start + 0.2))
                }
                textPreview = (id, next)
            }
        case .edge(let piece, let isStart):
            let near = snapped(time(point.x, width), width, excluding: isStart ? piece.start : piece.end)
            if moved {
                guide = near.guide
                edgePreview = near.time
                document.seek(toSource: near.time)
            }
        case .clip(let piece):
            let edge = nearestEdge(time(point.x, width))
            insertion = (edge >= piece.start - 0.001 && edge <= piece.end + 0.001) ? nil : edge
            NSCursor.closedHand.set()
        case .scrub:
            let near = snapped(time(point.x, width), width, includingPlayhead: false)
            guide = near.guide
            document.seek(toSource: near.time)
        case .trimStart:
            let near = snapped(time(point.x, width), width, excluding: document.timeline.trim.start)
            guide = near.guide
            let now = trimPreview ?? document.timeline.trim
            trimPreview = TimeSpan(min(near.time, now.end - EditTimeline.minimumPiece), now.end)
            document.seek(toSource: trimPreview?.start ?? near.time)             // show the frame the video will start on
        case .trimEnd:
            let near = snapped(time(point.x, width), width, excluding: document.timeline.trim.end)
            guide = near.guide
            let now = trimPreview ?? document.timeline.trim
            trimPreview = TimeSpan(now.start, max(near.time, now.start + EditTimeline.minimumPiece))
            document.seek(toSource: trimPreview?.end ?? near.time)
        case .pan(let origin):
            document.panTimeline(to: origin - Double(value.translation.width) / Double(laneWidth(width)) * view.duration)
        case .volume(let track, _):
            if moved { volumePreview = volume(atLine: point.y - soundTop(track)) }
        case .fadeIn:
            if moved { fadePreview = min(max(0, document.mapping.editedTime(forSource: time(point.x, width))), min(StudioAudio.maximumFade, document.editedDuration / 2)) }
        case .fadeOut:
            if moved { fadePreview = min(max(0, document.editedDuration - document.mapping.editedTime(forSource: time(point.x, width))), min(StudioAudio.maximumFade, document.editedDuration / 2)) }
        case .musicMove(let span):
            if moved {
                let start = min(max(0, span.start + travelled), max(0, document.editedDuration - StudioAudio.shortestMusic))
                musicPreview = TimeSpan(start, min(document.editedDuration, start + span.duration))
            }
        case .musicStart(let span):
            if moved {
                let earliest = max(0, span.start - document.audio.musicOffset)
                musicPreview = TimeSpan(min(max(earliest, span.start + travelled), span.end - StudioAudio.shortestMusic), span.end)
            }
        case .musicEnd(let span):
            if moved {
                let longest = document.audio.musicLoops ? document.editedDuration : min(document.editedDuration, span.start + document.musicFileDuration - document.audio.musicOffset)
                musicPreview = TimeSpan(span.start, max(span.start + StudioAudio.shortestMusic, min(longest, span.end + travelled)))
            }
        case .restore, .ignored, .none: break
        }
    }

    private func handleEnd(_ value: DragGesture.Value, _ width: CGFloat) {
        defer { drag = .none; trimPreview = nil; volumePreview = nil; fadePreview = nil; musicPreview = nil; guide = nil; insertion = nil; edgePreview = nil; textPreview = nil }
        let still = hypot(value.translation.width, value.translation.height) < 4
        switch drag {
        case .text(let id, let span, _):
            if let textPreview { document.setSpan(textPreview.span, ofText: id) }
            else {
                if document.annotations.contains(where: { $0.id == id }) { document.selectedLabel = id }
                document.panel = .text
                document.seek(toSource: min(span.start + 0.5, (span.start + span.end) / 2))
            }
        case .edge(let piece, let isStart):
            if let edgePreview { document.setEdge(of: piece, start: isStart, to: edgePreview) }
            else { document.selectedClip = piece; document.seek(toSource: time(value.startLocation.x, width)) }
        case .clip(let piece):
            NSCursor.arrow.set()
            if let insertion { document.movePiece(piece, to: insertion) }
        case .trimStart, .trimEnd:
            if let trimPreview, trimPreview != document.timeline.trim {
                // Name the one edge that moved, so the message and undo say which it was.
                if case .trimStart = drag { document.setTrim(start: trimPreview.start) } else { document.setTrim(end: trimPreview.end) }
            }
        case .restore(let inside):
            if still { document.restoreCut(at: inside) }
        case .volume(let track, let clip):
            if let volumePreview { document.setClipVolume(volumePreview, track: track) }
            else if still { document.seek(toSource: min(max(time(value.startLocation.x, width), clip.start), clip.end)) }
        case .fadeIn: if let fadePreview { document.setFade(in: fadePreview) }
        case .fadeOut: if let fadePreview { document.setFade(out: fadePreview) }
        case .musicMove(let span):
            if let musicPreview, abs(musicPreview.start - span.start) > 0.02 { document.moveMusic(to: musicPreview.start) }
            else if still { document.seek(toSource: time(value.startLocation.x, width)) }
        case .musicStart, .musicEnd:
            if let musicPreview { document.trimMusic(to: musicPreview) }
        case .scrub, .pan, .ignored, .none: break
        }
    }
}

/// Files dragged over the timeline: a line shows where they would go.
private struct TimelineDrop: DropDelegate {
    let document: StudioDocument
    @Binding var insertion: Double?
    let time: (CGFloat) -> Double

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [.fileURL, .plainText]) }

    /// A file address is also text, so files are told apart first.
    private func isText(_ info: DropInfo) -> Bool { !info.hasItemsConforming(to: [.fileURL]) }

    /// A transition goes to the join nearest to where it is held.
    @MainActor private func join(_ info: DropInfo) -> Double? {
        let moment = time(info.location.x)
        return document.timeline.joins.min { abs($0 - moment) < abs($1 - moment) }
    }

    @MainActor private func edge(_ info: DropInfo) -> Double? {
        let index = document.insertionIndex(at: time(info.location.x))
        return index < document.sequence.clips.count ? document.sequence.offsets[index] : document.sequence.duration
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        MainActor.assumeIsolated { insertion = isText(info) ? join(info) : edge(info) }
        return DropProposal(operation: .copy)
    }

    func dropExited(info: DropInfo) { insertion = nil }

    func performDrop(info: DropInfo) -> Bool {
        if isText(info), let provider = info.itemProviders(for: [.plainText]).first {
            let document = document
            return MainActor.assumeIsolated {
                let at = join(info)
                insertion = nil
                _ = provider.loadObject(ofClass: NSString.self) { object, _ in
                    guard let text = object as? String, let kind = TransitionDrag.kind(in: text) else { return }
                    Task { @MainActor in document.setTransition(kind, at: at) }
                }
                return at != nil
            }
        }
        let providers = info.itemProviders(for: [.fileURL])
        return MainActor.assumeIsolated {
            let at = time(info.location.x)
            insertion = nil
            StudioMedia.load(providers) { document.add($0, at: at) }
            return !providers.isEmpty
        }
    }
}

/// Choosing a music or voice-over file, from the timeline or the Audio panel.
@MainActor
enum StudioMusic {
    static func choose(for document: StudioDocument) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.message = "Choose a music or voice-over file"
        if panel.runModal() == .OK, let url = panel.url { document.setMusic(url) }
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
