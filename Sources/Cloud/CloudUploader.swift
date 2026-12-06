import CoreModels
import Foundation
import Platform
import UniformTypeIdentifiers

public enum CloudDestination: String, CaseIterable, Sendable {
    case none, s3, drive

    public var title: String {
        switch self {
        case .none: "Off"
        case .s3: "S3-compatible storage"
        case .drive: "Google Drive"
        }
    }
}

/// The saved secrets for the upload services. They are read only when an upload starts.
public enum CloudCredentials {
    public static let s3AccessAccount = "s3-access-key"
    public static let s3SecretAccount = "s3-secret-key"

    public static func s3Keys() -> (access: String, secret: String) {
        (Keychain.read(s3AccessAccount) ?? "", Keychain.read(s3SecretAccount) ?? "")
    }

    public static func saveS3(access: String, secret: String) {
        Keychain.write(access, account: s3AccessAccount)
        Keychain.write(secret, account: s3SecretAccount)
    }

    public static func forgetS3() {
        Keychain.delete(s3AccessAccount)
        Keychain.delete(s3SecretAccount)
    }
}

/// Everything an upload needs to know, gathered from Settings when the upload starts.
public struct CloudSettings: Sendable {
    public var destination: CloudDestination
    /// How the uploaded file is named. See `FilenameTemplate`. A `/` makes folders where the service has them.
    public var nameTemplate: String
    /// `nil` uploads in the same format as saving.
    public var format: ImageFileFormat?
    /// `nil` uses the format's usual quality.
    public var quality: Double?
    public var s3: S3Config
    public var drive: DriveOptions

    public init(destination: CloudDestination = .none, nameTemplate: String = CloudSettings.defaultNameTemplate, format: ImageFileFormat? = nil,
                quality: Double? = nil, s3: S3Config = S3Config(), drive: DriveOptions = DriveOptions()) {
        self.destination = destination
        self.nameTemplate = nameTemplate
        self.format = format
        self.quality = quality
        self.s3 = s3
        self.drive = drive
    }

    public static let defaultNameTemplate = "CaptureDeck {date} at {time}"
}

public enum CloudUploader {
    public static func provider(for settings: CloudSettings, transport: any CloudTransport = URLSessionCloudTransport()) -> (any CloudProvider)? {
        switch settings.destination {
        case .none: nil
        case .s3: S3Provider(config: settings.s3, transport: transport)
        case .drive: GoogleDriveProvider(options: settings.drive, transport: transport)
        }
    }

    /// The format and quality an image is uploaded in: the upload setting, or else how the user saves. A format this Mac cannot write becomes PNG.
    public static func resolvedFormat(settings: CloudSettings, saveFormat: ImageFileFormat, saveQuality: Double) -> (format: ImageFileFormat, quality: Double) {
        let wanted = settings.format ?? saveFormat
        let format = wanted.canEncode ? wanted : .png
        let quality = settings.format == nil ? saveQuality : (settings.quality ?? format.defaultQuality)
        return (format, quality)
    }

    /// The name the file gets on the service, with its extension.
    public static func objectName(template: String, date: Date, context: NamingContext, fileExtension: String) -> String {
        var template = template.trimmingCharacters(in: .whitespaces)
        if template.isEmpty { template = CloudSettings.defaultNameTemplate }
        // A name made only from the date can repeat within the same second and replace an earlier upload.
        let unique = ["{random}", "{uuid}", "{unix}", "{ms}", "{index}", "{timestamp}", "{ss}", "$s", "#"].contains { template.contains($0) }
        if !unique { template += "-{random}" }
        var context = context
        context.format = fileExtension
        let name = FilenameTemplate.renderPath(template, date: date, context: context)
        return "\(name).\(fileExtension)"
    }

    public static func contentType(for format: ImageFileFormat) -> String {
        format.contentType.preferredMIMEType ?? "application/octet-stream"
    }

    /// The type a video or picture file is sent as, from its extension.
    public static func contentType(forFile url: URL) -> String {
        UTType(filenameExtension: url.pathExtension.lowercased())?.preferredMIMEType ?? "application/octet-stream"
    }

    /// Uploads a file as it is, streamed from disk (a video is never read into memory). The name comes from the same template as pictures.
    public static func upload(file url: URL, settings: CloudSettings, context: NamingContext = NamingContext(kind: "recording"), date: Date = Date(),
                              transport: any CloudTransport = URLSessionCloudTransport(),
                              progress: (@Sendable (Double) -> Void)? = nil) async throws -> CloudLink {
        guard let provider = provider(for: settings, transport: transport) else { throw CloudError.notConfigured("Choose where to upload in Settings > Cloud Upload.") }
        let name = objectName(template: settings.nameTemplate, date: date, context: context, fileExtension: url.pathExtension.lowercased())
        return try await provider.upload(.file(url), name: name, contentType: contentType(forFile: url), progress: progress)
    }

    /// Encodes the picture in the chosen format and uploads it. Nothing here touches the main thread.
    public static func upload(_ image: CapturedImage, settings: CloudSettings, saveFormat: ImageFileFormat, saveQuality: Double,
                              context: NamingContext = NamingContext(), date: Date = Date(),
                              transport: any CloudTransport = URLSessionCloudTransport(),
                              progress: (@Sendable (Double) -> Void)? = nil) async throws -> CloudLink {
        guard let provider = provider(for: settings, transport: transport) else { throw CloudError.notConfigured("Choose where to upload in Settings > Cloud Upload.") }
        let (format, quality) = resolvedFormat(settings: settings, saveFormat: saveFormat, saveQuality: saveQuality)
        let data: Data
        do { data = try FileSaver().encodedData(image, format: format, quality: quality) } catch { throw CloudError.rejected("The picture could not be prepared as \(format.displayName).") }
        let name = objectName(template: settings.nameTemplate, date: date, context: context, fileExtension: format.fileExtension)
        return try await provider.upload(.data(data), name: name, contentType: contentType(for: format), progress: progress)
    }
}
