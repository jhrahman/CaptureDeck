import Foundation

/// What a `capturedeck://` link asks for. Made so Raycast, Alfred, Shortcuts and scripts can start things without a hotkey.
///
///     capturedeck://capture                  a region (the same as the region hotkey)
///     capturedeck://capture?mode=fullScreen  any capture mode by its name: region, fullScreen, activeWindow, allDisplays, windowObject,
///                                            freehand, fixedSize, scrollingWindow
///     capturedeck://ocr                      capture text from the screen
///     capturedeck://capture-last             repeat the last capture
///     capturedeck://record                   start recording (the default source), or stop if one is running
///     capturedeck://record?source=region     display, region or window
///     capturedeck://open?path=/path/to/file  open a picture, project or video
///     capturedeck://history, capturedeck://studio, capturedeck://settings
public enum URLCommand: Equatable, Sendable {
    case capture(modeID: String)
    case recordToggle
    case record(source: String)
    case open(URL)
    case history
    case studio
    case settings

    public static let scheme = "capturedeck"

    /// Every capture mode a link may name, so a link can never reach anything else.
    public static let captureModes: Set<String> = ["region", "fullScreen", "activeWindow", "allDisplays", "windowObject", "freehand", "fixedSize", "scrollingWindow"]
    public static let recordSources: Set<String> = ["display", "region", "window"]

    public static func parse(_ url: URL) -> URLCommand? {
        guard url.scheme?.lowercased() == scheme else { return nil }
        let parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        func value(_ name: String) -> String? { parts?.queryItems?.first { $0.name == name }?.value }
        // `capturedeck://capture` puts the word in the host; `capturedeck:capture` and `capturedeck:///capture` put it in the path.
        let word = (url.host ?? url.path.split(separator: "/").first.map(String.init) ?? "").lowercased()
        switch word {
        case "capture":
            let mode = value("mode") ?? "region"
            return captureModes.contains(mode) ? .capture(modeID: mode) : nil
        case "ocr", "text": return .capture(modeID: "captureText")
        case "capture-last", "repeat": return .capture(modeID: "repeatLast")
        case "record":
            guard let source = value("source") else { return .recordToggle }
            return recordSources.contains(source) ? .record(source: source) : nil
        case "open":
            guard let path = value("path"), path.hasPrefix("/") else { return nil }          // a full path only: nothing is guessed
            return .open(URL(fileURLWithPath: path))
        case "history": return .history
        case "studio": return .studio
        case "settings": return .settings
        default: return nil
        }
    }
}
