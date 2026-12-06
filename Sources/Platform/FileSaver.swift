import CoreGraphics
import CoreModels
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ImageFileFormat: String, CaseIterable, Sendable {
    case png, jpeg, heic, avif, tiff

    /// Format for a file extension such as "png" or "JPG"; nil if unsupported.
    public init?(fileExtension: String) {
        switch fileExtension.lowercased() {
        case "png": self = .png
        case "jpg", "jpeg": self = .jpeg
        case "heic", "heif": self = .heic
        case "avif": self = .avif
        case "tif", "tiff": self = .tiff
        default: return nil
        }
    }

    public var fileExtension: String {
        switch self {
        case .png: "png"
        case .jpeg: "jpg"
        case .heic: "heic"
        case .avif: "avif"
        case .tiff: "tiff"
        }
    }

    /// "PNG", "JPEG", "TIFF": how the format is named in the interface.
    public var displayName: String {
        switch self {
        case .png: "PNG"
        case .jpeg: "JPEG"
        case .heic: "HEIC"
        case .avif: "AVIF"
        case .tiff: "TIFF"
        }
    }

    /// One line on what the format is good for, for the Save menu.
    public var summary: String {
        switch self {
        case .png: "Sharp text, supports transparency"
        case .jpeg: "Small files, no transparency"
        case .heic: "Smallest on a Mac and iPhone"
        case .avif: "Smallest of all, newer apps only"
        case .tiff: "Lossless, for print work"
        }
    }

    /// Whether a quality setting makes a difference.
    public var isLossy: Bool { self == .jpeg || self == .heic || self == .avif }

    /// The quality (0...1) the format starts at.
    public var defaultQuality: Double {
        switch self {
        case .jpeg: 0.9
        case .heic: 0.8
        case .avif: 0.6
        case .png, .tiff: 1
        }
    }

    public var contentType: UTType { type }

    var type: UTType {
        switch self {
        case .png: .png
        case .jpeg: .jpeg
        case .heic: .heic
        case .avif: UTType("public.avif") ?? .image
        case .tiff: .tiff
        }
    }

    /// Whether this Mac can write the format. (HEIC and AVIF depend on the system version.)
    public var canEncode: Bool { Self.encodableTypes.contains(type.identifier) }

    /// The formats this Mac can write, in menu order.
    public static var available: [ImageFileFormat] { allCases.filter(\.canEncode) }

    private static let encodableTypes: Set<String> = Set((CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? [])
}

public enum FileSaveError: Error, Equatable {
    case cannotCreateFolder
    case encodingFailed
    case writeFailed
}

/// Saves captures to disk with a filename template. Never overwrites an existing file.
public struct FileSaver: Sendable {
    public init() {}

    @discardableResult
    public func save(
        _ image: CapturedImage,
        to folder: URL,
        template: String,
        format: ImageFileFormat,
        jpegQuality: Double = 0.9,
        date: Date = Date(),
        context: NamingContext = NamingContext()
    ) throws -> URL {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            throw FileSaveError.cannotCreateFolder
        }
        let data = try ImageEncoding.data(for: image, format: format, jpegQuality: jpegQuality)
        var context = context
        context.format = format.fileExtension
        let url = availableURL(in: folder, template: template, ext: format.fileExtension, date: date, context: context)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)      // a template can name subfolders
        } catch {
            throw FileSaveError.cannotCreateFolder
        }
        do {
            try data.write(to: url, options: .withoutOverwriting)
        } catch {
            throw FileSaveError.writeFailed
        }
        return url
    }

    /// The bytes of the picture in `format`, as they would be saved (for showing a file size, or uploading).
    public func encodedData(_ image: CapturedImage, format: ImageFileFormat, quality: Double = 0.9) throws -> Data {
        try ImageEncoding.data(for: image, format: format, jpegQuality: quality)
    }

    /// Writes to an exact location chosen by the user (Save As). Replaces an existing file.
    public func write(_ image: CapturedImage, to url: URL, format: ImageFileFormat, jpegQuality: Double = 0.9) throws {
        let data = try ImageEncoding.data(for: image, format: format, jpegQuality: jpegQuality)
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            throw FileSaveError.writeFailed
        }
    }

    /// With `#` in the template the sequence counts up to the first free name;
    /// otherwise " 2", " 3", ... is appended on a clash.
    func availableURL(in folder: URL, template: String, ext: String, date: Date, context: NamingContext = NamingContext()) -> URL {
        let fm = FileManager.default
        func url(_ name: String) -> URL { folder.appendingPathComponent(name).appendingPathExtension(ext) }
        // `/` in a template makes subfolders; every part is cleaned, and none can climb out of the save folder.
        func name(_ n: Int) -> String { FilenameTemplate.renderPath(template, date: date, sequence: n, context: context) }
        if FilenameTemplate.hasSequence(template) {
            var n = 1
            while fm.fileExists(atPath: url(name(n)).path) { n += 1 }
            return url(name(n))
        }
        let base = name(1)
        var candidate = url(base)
        var n = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = url("\(base) \(n)")
            n += 1
        }
        return candidate
    }
}

extension ImageEncoding {
    /// Encodes for a file. JPEG has no transparency, so it is flattened onto white first.
    static func data(for image: CapturedImage, format: ImageFileFormat, jpegQuality: Double) throws -> Data {
        var cgImage = image.cgImage
        if format == .jpeg, let flattened = flattenedOnWhite(cgImage) { cgImage = flattened }
        guard format.canEncode else { throw FileSaveError.encodingFailed }

        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, format.type.identifier as CFString, 1, nil) else {
            throw FileSaveError.encodingFailed
        }
        let dpi = 72 * image.scale
        var properties: [CFString: Any] = [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi]
        if format.isLossy { properties[kCGImageDestinationLossyCompressionQuality] = min(max(jpegQuality, 0.01), 1) }
        CGImageDestinationAddImage(destination, cgImage, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw FileSaveError.encodingFailed }
        return data as Data
    }

    private static func flattenedOnWhite(_ image: CGImage) -> CGImage? {
        guard let context = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(rect)
        context.draw(image, in: rect)
        return context.makeImage()
    }
}
