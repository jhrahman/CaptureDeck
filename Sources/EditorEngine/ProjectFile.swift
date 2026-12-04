import CoreGraphics
import CoreModels
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ProjectFileError: Error, Equatable {
    case notAProject
    case newerVersion(Int)
    case damaged
}

/// An editable project: the untouched capture plus every edit made to it, so a saved file can be opened later and each annotation
/// is still an object. (Saved as `.deck`; one JSON file with the original picture inside as PNG.)
public struct ProjectFile: Codable, Sendable {
    public static let fileExtension = "deck"
    public static let currentVersion = 1
    static let magic = "capturedeck.project"

    public var magicValue = ProjectFile.magic
    public var version = ProjectFile.currentVersion
    public var title: String
    /// Pixels per point of the original capture.
    public var scale: Double
    public var originalPNG: Data
    public var operations: [ImageOperation]
    public var annotations: [AnnotationRecord]
    public var adjustments: ImageAdjustments
    public var beautify: BeautifyStyle?
    public var measurementScale: MeasurementScale

    private enum CodingKeys: String, CodingKey {
        case magicValue = "format", version, title, scale, originalPNG, operations, annotations, adjustments, beautify, measurementScale
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        magicValue = try c.decode(String.self, forKey: .magicValue)
        version = try c.decode(Int.self, forKey: .version)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "Untitled"
        scale = try c.decodeIfPresent(Double.self, forKey: .scale) ?? 1
        originalPNG = try c.decode(Data.self, forKey: .originalPNG)
        operations = try c.decodeIfPresent([ImageOperation].self, forKey: .operations) ?? []
        annotations = try c.decodeIfPresent([AnnotationRecord].self, forKey: .annotations) ?? []
        adjustments = try c.decodeIfPresent(ImageAdjustments.self, forKey: .adjustments) ?? .none
        beautify = try c.decodeIfPresent(BeautifyStyle.self, forKey: .beautify)
        measurementScale = try c.decodeIfPresent(MeasurementScale.self, forKey: .measurementScale) ?? .pixels
    }

    init(title: String, scale: Double, originalPNG: Data, operations: [ImageOperation], annotations: [AnnotationRecord],
         adjustments: ImageAdjustments, beautify: BeautifyStyle?, measurementScale: MeasurementScale) {
        (self.title, self.scale, self.originalPNG, self.operations, self.annotations) = (title, scale, originalPNG, operations, annotations)
        (self.adjustments, self.beautify, self.measurementScale) = (adjustments, beautify, measurementScale)
    }

    public func encoded() throws -> Data { try AnnotationJSON.encode(self) }

    public static func decode(_ data: Data) throws -> ProjectFile {
        let file: ProjectFile
        do { file = try JSONDecoder().decode(ProjectFile.self, from: data) } catch { throw ProjectFileError.notAProject }
        guard file.magicValue == magic else { throw ProjectFileError.notAProject }
        guard file.version <= currentVersion else { throw ProjectFileError.newerVersion(file.version) }
        return file
    }

    /// Whether `data` is a project (cheap check, for choosing how to open a dropped file).
    public static func looksLikeProject(_ data: Data) -> Bool {
        data.prefix(2048).range(of: Data(magic.utf8)) != nil
    }
}

extension EditorDocument {
    /// The whole document as a project file's bytes.
    public func projectData() throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { throw ProjectFileError.damaged }
        CGImageDestinationAddImage(destination, original.cgImage, nil)
        guard CGImageDestinationFinalize(destination) else { throw ProjectFileError.damaged }
        let file = ProjectFile(title: title, scale: Double(original.scale), originalPNG: data as Data, operations: operations,
                               annotations: try annotations.map { try $0.record() }, adjustments: adjustments, beautify: beautify,
                               measurementScale: measurementScale)
        return try file.encoded()
    }

    /// Opens project bytes as a new document with its history of edits applied (undo starts empty).
    public static func project(from data: Data, fileURL: URL? = nil) throws -> EditorDocument {
        let file = try ProjectFile.decode(data)
        guard let source = CGImageSourceCreateWithData(file.originalPNG as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw ProjectFileError.damaged }
        let document = EditorDocument(original: CapturedImage(cgImage: image, scale: CGFloat(file.scale)), title: file.title, fileURL: fileURL)
        document.startsWithFullSelection = false
        guard document.restore(operations: file.operations, annotations: file.annotations.map { Annotation(record: $0) },
                               adjustments: file.adjustments, beautify: file.beautify, measurementScale: file.measurementScale) else {
            throw ProjectFileError.damaged
        }
        return document
    }
}

extension EditorDocument {
    /// Whether anything on the picture hides details (a blur, a pixelation, a redaction cover). A project keeps the original picture
    /// underneath, so what is hidden in the exported picture can be recovered from the project file.
    public var containsRedactions: Bool {
        annotations.contains { ["blur", "pixelate", "redactBrush"].contains($0.shape.shapeType) }
    }

    /// Writes the project to `url` (replacing a file already there), and from then on this is the document's project: ⌘S saves back to
    /// it, and the title follows its name. Marks the document as saved.
    public func saveProject(to url: URL) throws {
        let data = try projectData()
        try data.write(to: url, options: .atomic)
        projectURL = url
        title = url.deletingPathExtension().lastPathComponent
        markSaved()
    }

    /// Opens a project file as a document that remembers where it came from.
    public static func openProject(at url: URL) throws -> EditorDocument {
        let document = try project(from: try Data(contentsOf: url), fileURL: nil)
        document.projectURL = url
        document.title = url.deletingPathExtension().lastPathComponent
        return document
    }

    /// A project file name that does not exist yet in `folder`: "Name.deck", then "Name 2.deck"...
    public static func freeProjectURL(named name: String, in folder: URL) -> URL {
        let fm = FileManager.default
        var candidate = folder.appendingPathComponent(name).appendingPathExtension(ProjectFile.fileExtension)
        var n = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(name) \(n)").appendingPathExtension(ProjectFile.fileExtension)
            n += 1
        }
        return candidate
    }
}
