import Foundation
import Platform

/// The ids of the Cloud Upload settings, shared by the app and the editor so both read the same values.
public enum CloudSettingKey {
    public static let destination = "cloud.destination"
    public static let nameTemplate = "cloud.nameTemplate"
    public static let format = "cloud.format"
    public static let quality = "cloud.quality"
    public static let copyLink = "cloud.copyLink"
    public static let autoUpload = "cloud.autoUpload"
    public static let s3Endpoint = "cloud.s3.endpoint"
    public static let s3Region = "cloud.s3.region"
    public static let s3Bucket = "cloud.s3.bucket"
    public static let s3PublicRead = "cloud.s3.publicRead"
    public static let s3PublicURL = "cloud.s3.publicURL"
    public static let driveFolder = "cloud.drive.folder"
    public static let driveAnyone = "cloud.drive.anyone"
    public static let driveClientID = "cloud.drive.clientID"
    /// The upload format value that means "whatever format saving uses".
    public static let sameFormat = "same"
}

extension CloudSettings {
    /// Builds the settings from whatever store the caller has. The secrets are not read here, so it is cheap and safe to call often.
    public static func make(string: (String) -> String, bool: (String) -> Bool, double: (String) -> Double) -> CloudSettings {
        typealias K = CloudSettingKey
        let format = ImageFileFormat(rawValue: string(K.format))
        return CloudSettings(
            destination: CloudDestination(rawValue: string(K.destination)) ?? .none,
            nameTemplate: string(K.nameTemplate),
            format: format,
            quality: format == nil ? nil : double(K.quality),
            s3: S3Config(endpoint: string(K.s3Endpoint), region: string(K.s3Region), bucket: string(K.s3Bucket),
                         publicRead: bool(K.s3PublicRead), publicURLBase: string(K.s3PublicURL)),
            drive: DriveOptions(clientIDOverride: string(K.driveClientID), folderName: string(K.driveFolder), anyoneWithLink: bool(K.driveAnyone)))
    }

    /// The same settings with the saved S3 keys filled in. Reads the Keychain, so call it when an upload starts.
    public func withSavedSecrets() -> CloudSettings {
        var copy = self
        let keys = CloudCredentials.s3Keys()
        copy.s3.accessKey = keys.access
        copy.s3.secretKey = keys.secret
        return copy
    }
}
