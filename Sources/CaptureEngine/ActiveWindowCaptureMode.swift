import AppKit
import CoreGraphics
import CoreModels

/// Captures the frontmost application's main window on its own (transparent corners, no shadow).
public struct ActiveWindowCaptureMode: CaptureMode {
    public let id = "activeWindow"
    public let title = "Capture Active Window"
    public let defaultShortcut: KeyShortcut? = .digit(3, [.control, .shift])

    private let windowProvider: @Sendable () async -> CGWindowID?
    private let selector: any RegionSelecting
    private let displaysProvider: @Sendable () async -> [DisplayInfo]

    public init(
        windowProvider: @escaping @Sendable () async -> CGWindowID? = WindowLocator.frontmostWindowID,
        selector: any RegionSelecting = RegionSelector(),
        displaysProvider: @escaping @Sendable () async -> [DisplayInfo] = DisplayLocator.allDisplays
    ) {
        self.windowProvider = windowProvider
        self.selector = selector
        self.displaysProvider = displaysProvider
    }

    /// Freezes the screen, frames the active window in red, and captures it when the user clicks it (Esc cancels).
    public func run(_ context: CaptureContext) async throws -> CaptureResult {
        guard let windowID = await windowProvider() else {
            throw CaptureError.captureFailed("There is no active window to capture.")
        }
        let snapshots = try await SnapshotRegionCapture.snapshots(context, displaysProvider: displaysProvider)
        let finder = PinnedWindowFinder(windowID: windowID, bounds: WindowLocator.bounds(of: windowID) ?? .zero)
        let target = try await selector.pickTarget(on: snapshots, finder: finder)
        // Capture the window itself so nothing stacked on top of it appears in the result.
        let windowTarget = CaptureTarget.window(windowID)
        guard case .window = target else { return try SnapshotRegionCapture.crop(target, from: snapshots) }
        let image = try await context.grabber.capture(windowTarget, includeCursor: context.includeCursor)
        return .image(image.withSource(windowTarget))
    }
}

public enum WindowLocator {
    /// The frontmost window of the frontmost app (never CaptureDeck itself). When CaptureDeck is in front (its menu or one of its
    /// windows was just used), the topmost window of another app is meant.
    @Sendable public static func frontmostWindowID() async -> CGWindowID? {
        let pid = await MainActor.run { NSWorkspace.shared.frontmostApplication?.processIdentifier }
        let own = ProcessInfo.processInfo.processIdentifier
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        if let pid, pid != own, let found = pickWindow(from: info, ownerPID: pid) { return found }
        guard pid == own || pid == nil else { return nil }
        let others = info.compactMap { $0[kCGWindowOwnerPID as String] as? Int32 }.filter { $0 != own }
        return others.lazy.compactMap { pickWindow(from: info, ownerPID: $0) }.first
    }

    /// The window's frame in global display coordinates (top-left origin), or nil if it is gone.
    public static func bounds(of windowID: CGWindowID) -> CGRect? {
        let info = CGWindowListCopyWindowInfo([.optionIncludingWindow], windowID) as? [[String: Any]] ?? []
        guard let dict = info.first?[kCGWindowBounds as String] as? NSDictionary else { return nil }
        return CGRect(dictionaryRepresentation: dict)
    }

    /// `info` is ordered front to back. Picks the first normal-layer, visible, non-tiny window of the app.
    static func pickWindow(from info: [[String: Any]], ownerPID: pid_t) -> CGWindowID? {
        for window in info {
            guard (window[kCGWindowOwnerPID as String] as? Int32) == ownerPID,
                  (window[kCGWindowLayer as String] as? Int) == 0,
                  (window[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let width = bounds["Width"] as? Double, let height = bounds["Height"] as? Double,
                  width >= 50, height >= 50,
                  let number = window[kCGWindowNumber as String] as? Int else { continue }
            return CGWindowID(number)
        }
        return nil
    }
}
