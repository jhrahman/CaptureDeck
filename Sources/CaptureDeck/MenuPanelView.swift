import AVFoundation
import AppKit
import CoreModels
import DesignSystem
import History
import RecordingUI
import SwiftUI

/// The panel's colours: the design's dark values, and light ones to match.
enum MenuPalette {
    private static func rgb(_ value: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255, blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }
    private static func adaptive(_ dark: NSColor, _ light: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light })
    }
    static let panel = adaptive(rgb(0x1B1F23), rgb(0xF7F9FA))
    static let text = adaptive(rgb(0xE8ECEE), rgb(0x14202A))
    static let secondary = adaptive(rgb(0xB7C1C6), rgb(0x3D4C57))
    static let muted = adaptive(rgb(0x98A4AB), rgb(0x5B6870))
    static let accent = Color(nsColor: rgb(0x1D87A9))
    static let accentText = adaptive(rgb(0x5BB8D8), rgb(0x0F6683))
    static let tile = adaptive(NSColor(white: 1, alpha: 0.045), .white)
    static let hover = adaptive(NSColor(white: 1, alpha: 0.09), NSColor(white: 0, alpha: 0.06))
    static let border = adaptive(NSColor(white: 1, alpha: 0.08), NSColor(white: 0, alpha: 0.10))
    static let keycap = adaptive(NSColor(white: 1, alpha: 0.18), NSColor(white: 0, alpha: 0.18))
    static let recordDot = Color(nsColor: rgb(0xFF6B5E))
    static let stop = Color(nsColor: rgb(0xD63D31))                 // white on it passes 4.5:1
    static let recordText = adaptive(rgb(0xFF8A7F), rgb(0xB3261C))
}

/// The panel under the menu bar icon: capture, record, recent work and tools, with settings along the bottom.
struct MenuPanelView: View {
    @ObservedObject var model: MenuPanelModel
    static let width: CGFloat = 380

    var body: some View {
        VStack(spacing: 0) {
            header
            VStack(spacing: 16) {
                if model.recording.phase == .idle {
                    captureSection
                    recordSection
                    recentSection
                    toolsSection
                } else {
                    recordingSection
                }
            }
            .padding(.horizontal, 16)
            footer.padding(.top, 14)
        }
        .frame(width: Self.width)
        .foregroundStyle(MenuPalette.text)
        .background(MenuPalette.panel)
    }

    private var header: some View {
        HStack(spacing: 10) {
            BrandMark().frame(width: 30, height: 30)
            Text("CaptureDeck").font(.system(size: 15, weight: .semibold))
            Spacer()
            Text(AppInfo.displayVersion).font(.system(size: 11, design: .monospaced)).foregroundStyle(MenuPalette.muted)
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 12)
        .accessibilityElement(children: .combine)
    }

    private func heading(_ title: String, _ trailing: String = "") -> some View {
        HStack {
            Text(title).font(.system(size: 10.5, weight: .semibold)).tracking(0.9).accessibilityAddTraits(.isHeader)
            Spacer()
            if !trailing.isEmpty { Text(trailing).font(.system(size: 10.5, weight: .medium, design: .monospaced)) }
        }
        .foregroundStyle(MenuPalette.muted).padding(.horizontal, 2).frame(height: 16)
    }

    private func label(_ title: String, _ shortcut: KeyShortcut?) -> String { shortcut.map { "\(title), \($0.displayString)" } ?? title }

    // MARK: Capture

    private var captureSection: some View {
        VStack(spacing: 8) {
            heading("CAPTURE", model.modifierSymbols.isEmpty ? "" : "\(model.modifierSymbols) + key")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(Array(model.tiles.enumerated()), id: \.element.id) { index, capture in
                    tile(capture, primary: index == 0)
                }
            }
            HStack(spacing: 8) {
                ForEach(model.pills) { capture in
                    Button { model.perform(.capture(capture.id)) } label: {
                        HStack(spacing: 7) {
                            MenuIcon(layers: capture.id == "captureText" ? MenuIcon.grabText : MenuIcon.repeatLast).frame(width: 15, height: 15)
                            Text(model.shortTitle(capture)).font(.system(size: 12))
                            Spacer(minLength: 4)
                            if let key = model.keycap(capture.shortcut) { Keycap(key) }
                        }
                        .padding(.horizontal, 10).frame(height: 34)
                    }
                    .buttonStyle(MenuButtonStyle(radius: 9, filled: true))
                    .help(capture.title).accessibilityLabel(label(capture.title, capture.shortcut))
                }
            }
        }
    }

    private func tile(_ capture: MenuPanelModel.Capture, primary: Bool) -> some View {
        Button { model.perform(.capture(capture.id)) } label: {
            VStack(spacing: 5) {
                MenuIcon(layers: MenuIcon.capture(capture.id), grid: 28, line: 1.6).frame(width: 28, height: 28)
                Text(model.shortTitle(capture)).font(.system(size: 11.5)).lineLimit(1).minimumScaleFactor(0.85)
                Keycap(model.keycap(capture.shortcut) ?? " ").opacity(capture.shortcut == nil ? 0 : 1)
            }
            .frame(maxWidth: .infinity).padding(.top, 11).padding(.bottom, 8)
        }
        .buttonStyle(MenuTileStyle(primary: primary))
        .help(capture.title).accessibilityLabel(label(capture.title, capture.shortcut))
    }

    // MARK: Record

    private var recordSection: some View {
        VStack(spacing: 8) {
            heading("RECORD", model.recordShortcut?.displayString ?? "")
            HStack(spacing: 2) {
                recordButton("Screen", "display", "Record the full screen")
                recordButton("Region", "region", "Record a region you drag")
                recordButton("Window", "window", "Record a window you click")
                Button { model.perform(.recordLast) } label: { recordLabel("Last", filled: false) }
                    .buttonStyle(MenuButtonStyle(radius: 8))
                    .disabled(!model.recording.hasLastRegion).opacity(model.recording.hasLastRegion ? 1 : 0.4)
                    .help(model.recording.hasLastRegion ? "Record the same region as last time" : "Record a region once, then repeat it here")
                    .accessibilityLabel("Record the last region again")
            }
            .padding(3)
            .background(RoundedRectangle(cornerRadius: 11).fill(MenuPalette.tile))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(MenuPalette.border))
        }
    }

    private func recordLabel(_ title: String, filled: Bool) -> some View {
        HStack(spacing: 6) {
            ZStack {
                if filled { Circle().fill(MenuPalette.recordDot) } else { Circle().strokeBorder(MenuPalette.recordDot, lineWidth: 1.6) }
            }.frame(width: 9, height: 9)
            Text(title).font(.system(size: 12))
        }
        .frame(maxWidth: .infinity).frame(height: 32)
    }

    private func recordButton(_ title: String, _ source: String, _ help: String) -> some View {
        // The filled dot marks the source the record shortcut starts with.
        let preferred = model.preferredSource == source
        return Button { model.perform(.record(source)) } label: { recordLabel(title, filled: preferred) }
            .buttonStyle(MenuButtonStyle(radius: 8))
            .help(preferred && model.recordShortcut != nil ? "\(help) (\(model.recordShortcut!.displayString))" : help)
            .accessibilityLabel(preferred ? label(help, model.recordShortcut) : help)
    }

    // MARK: While recording

    private var recordingSection: some View {
        let phase = model.recording.phase
        let running = phase == .recording || phase == .paused
        return VStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    Circle().fill(MenuPalette.recordDot).frame(width: 8, height: 8)
                    Text(phase == .starting ? "STARTING" : phase == .paused ? "PAUSED" : phase == .finishing ? "SAVING" : "RECORDING")
                        .font(.system(size: 10.5, weight: .semibold)).tracking(0.9).foregroundStyle(MenuPalette.recordText)
                }
                if running {
                    Text(RecordingControlsModel.clock(model.recording.elapsed)).font(.system(size: 36, weight: .medium, design: .monospaced))
                    if let summary = model.recording.summary { Text(summary).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(MenuPalette.secondary) }
                } else {
                    Text(phase == .starting ? "The recording is about to begin" : "Finishing the file").font(.system(size: 12)).foregroundStyle(MenuPalette.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 14)
            .background(RoundedRectangle(cornerRadius: 12).fill(MenuPalette.recordDot.opacity(0.1)))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(MenuPalette.recordDot.opacity(0.35)))
            .accessibilityElement(children: .combine)

            if running {
                HStack(spacing: 8) {
                    Button { model.perform(.pauseResume) } label: {
                        Label(phase == .paused ? "Resume" : "Pause", systemImage: phase == .paused ? "play.fill" : "pause.fill")
                            .font(.system(size: 13, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 44)
                    }
                    .buttonStyle(MenuButtonStyle(radius: 11, filled: true))
                    Button { model.perform(.stop) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "stop.fill")
                            Text("Stop")
                            if let key = model.recordShortcut?.displayString { Text(key).font(.system(size: 10.5, design: .monospaced)).opacity(0.85) }
                        }
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).frame(maxWidth: .infinity).frame(height: 44)
                        .background(RoundedRectangle(cornerRadius: 11).fill(MenuPalette.stop))
                    }
                    .buttonStyle(.plain).accessibilityLabel(label("Stop recording", model.recordShortcut))
                }
                Button { model.perform(.restart) } label: { Text("Discard and start over").font(.system(size: 12)).frame(maxWidth: .infinity).frame(height: 28) }
                    .buttonStyle(MenuButtonStyle(radius: 8)).foregroundStyle(MenuPalette.secondary)

                heading("SCREENSHOT WHILE RECORDING", model.modifierSymbols.isEmpty ? "" : "\(model.modifierSymbols) + key").padding(.top, 8)
                HStack(spacing: 8) {
                    ForEach(["region", "activeWindow", "fullScreen"].compactMap { id in model.captures.first { $0.id == id } }) { tile($0, primary: false) }
                }
            } else if phase == .starting {
                Button { model.perform(.cancelRecording) } label: { Text("Cancel").font(.system(size: 13, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 44) }
                    .buttonStyle(MenuButtonStyle(radius: 11, filled: true))
            }
        }
    }

    // MARK: Recent

    private var recentSection: some View {
        VStack(spacing: 8) {
            HStack(spacing: 2) {
                Text("RECENT").font(.system(size: 10.5, weight: .semibold)).tracking(0.9).foregroundStyle(MenuPalette.muted).accessibilityAddTraits(.isHeader)
                Spacer()
                if model.recentKind == .videos, !model.videos.isEmpty {
                    Button { model.perform(.clearVideos) } label: { Text("Clear").font(.system(size: 11)).padding(.horizontal, 8).frame(height: 20) }
                        .buttonStyle(MenuButtonStyle(radius: 6)).foregroundStyle(MenuPalette.muted).help("Forget the recent videos. The files stay.")
                }
                tab("Images", .images)
                tab("Videos", .videos)
            }
            .frame(height: 20)
            HStack(spacing: 6) {
                if model.recentKind == .images {
                    if !model.historyEnabled { empty("Capture history is turned off") }
                    else if model.images.isEmpty { empty("Your captures appear here") }
                    else {
                        ForEach(model.images.prefix(4)) { entry in
                            RecentThumb(source: .image(model.thumbnailURL(entry.id)), badge: nil, label: "Capture, \(entry.date.formatted(.relative(presentation: .named)))") {
                                model.perform(.openImage(entry.id))
                            }
                        }
                    }
                } else if model.videos.isEmpty {
                    empty("Videos you open or save appear here")
                } else {
                    ForEach(model.videos.prefix(4)) { video in
                        RecentThumb(source: .video(video.url), badge: "play.fill", label: "\(video.url.deletingPathExtension().lastPathComponent), \(video.date.formatted(.relative(presentation: .named)))") {
                            model.perform(.openVideo(video.url))
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(height: 52)
        }
    }

    private func tab(_ title: String, _ kind: MenuPanelModel.RecentKind) -> some View {
        Button { model.recentKind = kind } label: {
            Text(title).font(.system(size: 11, weight: .medium)).padding(.horizontal, 8).frame(height: 20)
                .background(RoundedRectangle(cornerRadius: 6).fill(model.recentKind == kind ? MenuPalette.hover : .clear))
        }
        .buttonStyle(.plain).foregroundStyle(model.recentKind == kind ? MenuPalette.text : MenuPalette.muted)
        .accessibilityAddTraits(model.recentKind == kind ? .isSelected : [])
    }

    private func empty(_ text: String) -> some View {
        Text(text).font(.system(size: 11.5)).foregroundStyle(MenuPalette.muted).frame(maxWidth: .infinity).frame(height: 52)
            .background(RoundedRectangle(cornerRadius: 7).strokeBorder(MenuPalette.border, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
    }

    // MARK: Tools

    private var toolsSection: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
            tool("Editor", MenuIcon.editor, .editor, model.hasOpenEditors ? "Show the open editor" : "Open the editor")
            tool("Studio", MenuIcon.studio, .studio, "Studio video editor", shortcut: model.studioShortcut)
            tool("History", MenuIcon.history, .history, "Capture history", shortcut: model.historyShortcut)
            tool("Clipboard", MenuIcon.clipboard, .clipboard, "Edit the image on the clipboard")
            tool("Pin clip", MenuIcon.pin, .pinClipboard, "Pin the image on the clipboard above other windows")
            tool("Open", MenuIcon.folder, .open, "Open an image or a video file")
        }
    }

    private func tool(_ title: String, _ icon: [MenuIcon.Layer], _ action: MenuPanelModel.Action, _ help: String, shortcut: KeyShortcut? = nil) -> some View {
        Button { model.perform(action) } label: {
            HStack(spacing: 6) {
                MenuIcon(layers: icon).frame(width: 15, height: 15)
                Text(title).font(.system(size: 12)).lineLimit(1).fixedSize()
                Spacer(minLength: 0)
                if let key = model.keycap(shortcut) { Keycap(key) }
            }
            .padding(.horizontal, 8).frame(height: 34)
        }
        .buttonStyle(MenuButtonStyle(radius: 9, bordered: true))
        .help(help).accessibilityLabel(label(help, shortcut))
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 2) {
            Button { model.perform(.togglePanel) } label: {
                HStack(spacing: 5) {
                    if model.panelVisible { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(MenuPalette.accentText) }
                    Text("Panel").fixedSize()
                    if let key = model.keycap(model.panelShortcut) { Keycap(key) }
                }.padding(.horizontal, 6).frame(height: 30)
            }
            .buttonStyle(MenuButtonStyle(radius: 7))
            .help(model.panelVisible ? "Hide the capture panel" : "Show the capture panel")
            .accessibilityLabel(label(model.panelVisible ? "Hide the capture panel" : "Show the capture panel", model.panelShortcut))

            Button { model.perform(.toggleSound) } label: {
                HStack(spacing: 6) {
                    ZStack(alignment: model.soundOn ? .trailing : .leading) {
                        Capsule().fill(model.soundOn ? MenuPalette.accent : MenuPalette.keycap).frame(width: 22, height: 13)
                        Circle().fill(.white).frame(width: 9, height: 9).padding(.horizontal, 2)
                    }
                    Text("Sound").fixedSize()
                }.padding(.horizontal, 6).frame(height: 30)
            }
            .buttonStyle(MenuButtonStyle(radius: 7))
            .help("Play a sound after each capture")
            .accessibilityLabel("Capture sound").accessibilityValue(model.soundOn ? "On" : "Off")

            Spacer(minLength: 4)

            HStack(spacing: 2) {
                appearanceButton("system", MenuIcon.system, "Follow the system's appearance")
                appearanceButton("light", MenuIcon.sun, "Light appearance")
                appearanceButton("darkAsh", MenuIcon.moon, "Dark appearance")
            }
            .padding(2).background(RoundedRectangle(cornerRadius: 8).fill(MenuPalette.hover.opacity(0.7)))
            .accessibilityElement(children: .contain).accessibilityLabel("Appearance")

            Button { model.perform(.settings) } label: { MenuIcon(layers: MenuIcon.gear).frame(width: 15, height: 15).frame(width: 30, height: 30) }
                .buttonStyle(MenuButtonStyle(radius: 7)).help("Settings (⌘,)").accessibilityLabel("Settings, Command comma")
            Button { model.perform(.quit) } label: {
                HStack(spacing: 5) { Text("Quit").fixedSize(); Keycap("⌘Q") }.padding(.horizontal, 6).frame(height: 30)
            }
            .buttonStyle(MenuButtonStyle(radius: 7)).help("Quit CaptureDeck").accessibilityLabel("Quit CaptureDeck, Command Q")
        }
        .font(.system(size: 12)).foregroundStyle(MenuPalette.secondary)
        .padding(.horizontal, 10).padding(.vertical, 8)
        .overlay(alignment: .top) { Rectangle().fill(MenuPalette.border).frame(height: 1) }
    }

    private func appearanceButton(_ value: String, _ icon: [MenuIcon.Layer], _ help: String) -> some View {
        let on = model.appearance == value
        return Button { model.perform(.appearance(value)) } label: {
            MenuIcon(layers: icon).frame(width: 13, height: 13).frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 6).fill(on ? MenuPalette.keycap : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(on ? MenuPalette.text : MenuPalette.muted)
        .help(help).accessibilityLabel(help).accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct Keycap: View {
    let key: String
    init(_ key: String) { self.key = key }
    var body: some View {
        Text(key).font(.system(size: 10.5, weight: .medium, design: .monospaced)).foregroundStyle(MenuPalette.muted).lineLimit(1).fixedSize()
            .padding(.horizontal, 5).frame(minWidth: 18, minHeight: 15)
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(MenuPalette.keycap))
    }
}

/// A row button: a wash under the pointer, a little stronger while pressed.
private struct MenuButtonStyle: ButtonStyle {
    var radius: CGFloat
    var filled = false
    var bordered = false
    func makeBody(configuration: Configuration) -> some View { Content(configuration: configuration, style: self) }

    struct Content: View {
        let configuration: ButtonStyleConfiguration
        let style: MenuButtonStyle
        @State private var hovering = false
        var body: some View {
            configuration.label
                .background(RoundedRectangle(cornerRadius: style.radius).fill(configuration.isPressed || hovering ? MenuPalette.hover : (style.filled ? MenuPalette.tile : .clear)))
                .overlay(RoundedRectangle(cornerRadius: style.radius).strokeBorder(style.filled || style.bordered ? MenuPalette.border : .clear))
                .opacity(configuration.isPressed ? 0.75 : 1)
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}

/// A capture tile: under the pointer (and always on the primary one) it takes the accent and viewfinder corners.
private struct MenuTileStyle: ButtonStyle {
    var primary: Bool
    func makeBody(configuration: Configuration) -> some View { Content(configuration: configuration, primary: primary) }

    struct Content: View {
        let configuration: ButtonStyleConfiguration
        let primary: Bool
        @State private var hovering = false
        var body: some View {
            let lit = primary || hovering
            configuration.label
                .background(RoundedRectangle(cornerRadius: 10).fill(lit ? MenuPalette.accent.opacity(hovering ? 0.26 : 0.18) : MenuPalette.tile))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(lit ? MenuPalette.accentText.opacity(0.45) : MenuPalette.border))
                .overlay { if lit { ViewfinderTicks().stroke(MenuPalette.accentText, lineWidth: 1.5) } }
                .opacity(configuration.isPressed ? 0.7 : 1)
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}

private struct ViewfinderTicks: Shape {
    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: 5.75, dy: 5.75), length: CGFloat = 7
        var path = Path()
        for (corner, dx, dy) in [(CGPoint(x: r.minX, y: r.minY), 1.0, 1.0), (CGPoint(x: r.maxX, y: r.minY), -1, 1),
                                 (CGPoint(x: r.minX, y: r.maxY), 1, -1), (CGPoint(x: r.maxX, y: r.maxY), -1, -1)] {
            path.move(to: CGPoint(x: corner.x + length * dx, y: corner.y))
            path.addLine(to: corner)
            path.addLine(to: CGPoint(x: corner.x, y: corner.y + length * dy))
        }
        return path
    }
}

/// A small picture of a recent capture or video, read off the main thread when the panel opens.
private struct RecentThumb: View {
    enum Source: Hashable { case image(URL?), video(URL) }
    let source: Source
    let badge: String?
    let label: String
    let action: () -> Void
    @State private var picture: CGImage?
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            ZStack {
                MenuPalette.tile
                if let picture { Image(decorative: picture, scale: 2).resizable().scaledToFill() }
            }
            .frame(width: 80, height: 52).clipped()
            .overlay(alignment: .bottomTrailing) {
                if let badge {
                    Image(systemName: badge).font(.system(size: 7)).foregroundStyle(.white).padding(4).background(Circle().fill(.black.opacity(0.65))).padding(3)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(hovering ? MenuPalette.accentText : MenuPalette.border, lineWidth: hovering ? 1.5 : 1))
        }
        .buttonStyle(.plain).onHover { hovering = $0 }.help(label).accessibilityLabel(label)
        .task(id: source) { picture = await Self.load(source) }
    }

    private static func load(_ source: Source) async -> CGImage? {
        switch source {
        case .image(let url):
            guard let url else { return nil }
            return await Task.detached(priority: .userInitiated) { HistoryImages.thumbnail(at: url, maxEdge: 200) }.value
        case .video(let url):
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 200, height: 200)
            return try? await generator.image(at: CMTime(seconds: 0.5, preferredTimescale: 600)).image
        }
    }
}
