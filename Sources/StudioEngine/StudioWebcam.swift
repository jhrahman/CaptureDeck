import CoreGraphics
import Foundation

public enum WebcamCorner: String, Codable, CaseIterable, Sendable {
    case topLeft, topRight, bottomLeft, bottomRight
    public var title: String {
        switch self {
        case .topLeft: "Top left"
        case .topRight: "Top right"
        case .bottomLeft: "Bottom left"
        case .bottomRight: "Bottom right"
        }
    }
}

public enum WebcamShape: String, Codable, CaseIterable, Sendable {
    case circle, rounded
    public var title: String { self == .circle ? "Circle" : "Rounded" }
}

/// How the camera picture sits over the recording.
public struct WebcamStyle: Codable, Equatable, Sendable {
    public var visible = true
    public var corner = WebcamCorner.bottomRight
    /// The bubble's width as a fraction of the recording's width.
    public var size = 0.2
    public var shape = WebcamShape.circle
    /// A mirror image, as a camera preview shows it.
    public var mirrored = true

    public init(visible: Bool = true, corner: WebcamCorner = .bottomRight, size: Double = 0.2, shape: WebcamShape = .circle, mirrored: Bool = true) {
        self.visible = visible; self.corner = corner; self.size = min(max(size, 0.1), 0.45); self.shape = shape; self.mirrored = mirrored
    }
}

/// A camera recording made along with the screen, and how to show it.
public struct WebcamSetup: Sendable {
    public var url: URL
    /// Seconds the camera started after the screen did (negative: before it).
    public var offset: Double
    public var style: WebcamStyle
    public init(url: URL, offset: Double = 0, style: WebcamStyle = WebcamStyle()) { self.url = url; self.offset = offset; self.style = style }
    var draws: Bool { style.visible }
}

/// What is saved beside a camera file: where it lines up with the screen recording.
public struct WebcamInfo: Codable, Equatable, Sendable {
    public var offset: Double
    public init(offset: Double) { self.offset = offset }

    public static func file(forCamera url: URL) -> URL { url.deletingPathExtension().appendingPathExtension("json") }
    public func write(forCamera url: URL) throws { try JSONEncoder().encode(self).write(to: Self.file(forCamera: url), options: .atomic) }
    public static func read(forCamera url: URL) -> WebcamInfo? {
        (try? Data(contentsOf: file(forCamera: url))).flatMap { try? JSONDecoder().decode(WebcamInfo.self, from: $0) }
    }
}
