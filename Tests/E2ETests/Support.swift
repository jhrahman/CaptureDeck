import AVFoundation
import AppKit
import CoreGraphics
import CoreModels
import Foundation
import ImageIO
import ScreenCaptureKit
import Testing

/// Shared helpers for the end-to-end suites. These suites use the real capture and recording engines, so they need
/// Screen Recording permission for whatever runs them; without it they fail with a clear message instead of passing falsely.
enum Screen {
    static var main: CGDirectDisplayID { CGMainDisplayID() }

    /// The main display's size in real pixels.
    static var pixelSize: CGSize {
        guard let mode = CGDisplayCopyDisplayMode(main) else { return .zero }
        return CGSize(width: mode.pixelWidth, height: mode.pixelHeight)
    }

    /// True when real capture can work right now: permission granted, the screen is not locked, and the display is awake.
    /// The real-capture suites are switched off (and reported as skipped, never as passed) when this is false.
    static var captureIsPossible: Bool {
        guard CGPreflightScreenCaptureAccess() else { return false }
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        if (session?["CGSSessionScreenIsLocked"] as? Bool) == true { return false }
        return CGDisplayIsAsleep(main) == 0
    }

    static let needsScreen: Comment = "Needs Screen Recording permission and an unlocked, awake screen. Run it again with the screen on."

    /// Fails the test early, in words, if the machine has not allowed screen capture.
    static func requireAccess() throws {
        try #require(CGPreflightScreenCaptureAccess(), "Screen Recording permission is not granted to the process running the tests")
    }

    /// A window of another app that is on screen and big enough to be worth capturing, or nil.
    static func someOtherWindow() async -> SCWindow? {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) else { return nil }
        let me = ProcessInfo.processInfo.processIdentifier
        return content.windows.first {
            $0.isOnScreen && $0.windowLayer == 0 && $0.frame.width >= 300 && $0.frame.height >= 200
                && $0.owningApplication?.processID != me && $0.owningApplication?.applicationName.isEmpty == false
        }
    }
}

/// How many different colours a picture holds (a coarse count): a blank or black capture has almost none.
func colorVariety(_ image: CGImage) -> Int {
    guard let data = rgba(image, width: 64, height: 40) else { return 0 }
    var seen = Set<UInt32>()
    for i in stride(from: 0, to: data.count, by: 4) { seen.insert(UInt32(data[i] >> 3) << 10 | UInt32(data[i + 1] >> 3) << 5 | UInt32(data[i + 2] >> 3)) }
    return seen.count
}

/// The picture redrawn at a small fixed size as RGBA bytes, for comparing two pictures.
func rgba(_ image: CGImage, width: Int, height: Int) -> [UInt8]? {
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    guard let context = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    context.interpolationQuality = .medium
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    return bytes
}

/// 0 for identical pictures; larger the more they differ.
func pictureDifference(_ a: CGImage, _ b: CGImage) -> Double {
    guard let x = rgba(a, width: 48, height: 30), let y = rgba(b, width: 48, height: 30) else { return .infinity }
    return zip(x, y).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(x.count)
}

func decodeImage(_ data: Data) -> CGImage? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
    return CGImageSourceCreateImageAtIndex(source, 0, nil)
}

func tempURL(_ ext: String, _ stem: String = "e2e") -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("\(stem)-\(UUID().uuidString).\(ext)")
}

/// Runs `work`, failing the test if it takes longer than `seconds` (a stuck system call must not hold up the whole run).
func withDeadline<T: Sendable>(_ seconds: Double, _ what: String, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await work() }
        group.addTask {
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            throw DeadlineError(what: what, seconds: seconds)
        }
        defer { group.cancelAll() }
        return try await group.next()!
    }
}

struct DeadlineError: Error, CustomStringConvertible {
    let what: String
    let seconds: Double
    var description: String { "\(what) did not finish within \(Int(seconds)) seconds" }
}
