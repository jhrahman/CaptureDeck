import CoreGraphics
import CoreModels
import Foundation
import Platform
import Testing
@testable import Cloud

struct CloudUploaderTests {
    private let s3 = S3Config(endpoint: "https://s3.example.com", region: "us-east-1", bucket: "b", accessKey: "A", secretKey: "S")

    private func image() -> CapturedImage {
        let ctx = CGContext(data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.9, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
        return CapturedImage(cgImage: ctx.makeImage()!, scale: 1)
    }

    @Test func aNameWithoutAUniquePartGetsARandomOne() {
        let context = NamingContext(random: { "abcd1234" })
        #expect(CloudUploader.objectName(template: "Shot {date}", date: fixedDate, context: context, fileExtension: "png") == "Shot 2026-12-05-abcd1234.png")
        // File names use the user's own clock, so the expected text is built with the same calendar.
        let clock = FilenameTemplate.render("{HH}{mm}{ss}", date: fixedDate)
        #expect(CloudUploader.objectName(template: "Shot {timestamp}", date: fixedDate, context: context, fileExtension: "png").hasSuffix("-\(clock).png"))
        let time = FilenameTemplate.render("{time}", date: fixedDate)
        #expect(CloudUploader.objectName(template: "", date: fixedDate, context: context, fileExtension: "jpg").hasSuffix(" at \(time)-abcd1234.jpg"))
    }

    @Test func foldersAndAppNamesComeFromTheTemplate() {
        let context = NamingContext(app: "Safari", kind: "screenshot", random: { "r4nd0m12" })
        let name = CloudUploader.objectName(template: "{yyyy}/{MM}/{dd}/{app}-{random}.{format}", date: fixedDate, context: context, fileExtension: "webp")
        #expect(name == "2026/12/05/Safari-r4nd0m12.webp.webp")
    }

    @Test func theUploadFormatFollowsTheSettingOrTheSaveFormat() {
        var settings = CloudSettings(destination: .s3, s3: s3)
        #expect(CloudUploader.resolvedFormat(settings: settings, saveFormat: .heic, saveQuality: 0.7) == (.heic, 0.7).self as (format: ImageFileFormat, quality: Double))
        settings.format = .jpeg
        settings.quality = 0.5
        let jpeg = CloudUploader.resolvedFormat(settings: settings, saveFormat: .png, saveQuality: 1)
        #expect(jpeg.format == .jpeg && jpeg.quality == 0.5)
        settings.quality = nil
        #expect(CloudUploader.resolvedFormat(settings: settings, saveFormat: .png, saveQuality: 1).quality == ImageFileFormat.jpeg.defaultQuality)
    }

    @Test func thePictureIsSentInTheChosenFormatWithItsOwnContentType() async throws {
        for (format, magic, mime) in [(ImageFileFormat.png, [0x89, 0x50, 0x4E, 0x47], "image/png"), (.jpeg, [0xFF, 0xD8, 0xFF], "image/jpeg")] {
            let fake = FakeTransport()
            let settings = CloudSettings(destination: .s3, nameTemplate: "{yyyy}/{MM}/{app}-{random}", format: format, s3: s3)
            let link = try await CloudUploader.upload(image(), settings: settings, saveFormat: .tiff, saveQuality: 1,
                                                      context: NamingContext(app: "Notes", random: { "zzzzzzzz" }), date: fixedDate, transport: fake)
            let call = try #require(fake.calls.first)
            #expect(call.request.value(forHTTPHeaderField: "Content-Type") == mime)
            #expect(Array(bodyData(call.body).prefix(magic.count)) == magic.map(UInt8.init))
            #expect(link.url.path == "/b/2026/12/Notes-zzzzzzzz.\(format.fileExtension)")
        }
    }

    @Test func aVideoFileIsSentAsItIsWithItsOwnTypeAndName() async throws {
        let video = FileManager.default.temporaryDirectory.appendingPathComponent("upload-\(UUID().uuidString).mp4")
        let bytes = Data((0..<5000).map { UInt8(truncatingIfNeeded: $0) })
        try bytes.write(to: video)
        defer { try? FileManager.default.removeItem(at: video) }
        let fake = FakeTransport()
        let settings = CloudSettings(destination: .s3, nameTemplate: "{yyyy}/{kind}-{random}", s3: s3)
        let link = try await CloudUploader.upload(file: video, settings: settings, context: NamingContext(kind: "recording", random: { "abcd1234" }), date: fixedDate, transport: fake)
        let call = try #require(fake.calls.first)
        #expect(call.request.value(forHTTPHeaderField: "Content-Type") == "video/mp4")
        #expect(bodyData(call.body) == bytes)
        #expect(link.url.path == "/b/2026/recording-abcd1234.mp4")
        for (name, type) in [("a.mov", "video/quicktime"), ("a.GIF", "image/gif"), ("a.unknownext", "application/octet-stream")] {
            #expect(CloudUploader.contentType(forFile: URL(fileURLWithPath: "/tmp/\(name)")) == type)
        }
    }

    @Test func uploadingWithNoDestinationExplainsWhy() async {
        await #expect(throws: CloudError.notConfigured("Choose where to upload in Settings > Cloud Upload.")) {
            _ = try await CloudUploader.upload(image(), settings: CloudSettings(), saveFormat: .png, saveQuality: 1, transport: FakeTransport())
        }
    }

    @Test func s3KeysLiveInTheKeychainAndCanBeForgotten() {
        CloudCredentials.saveS3(access: "AK-test", secret: "SK-test")
        #expect(CloudCredentials.s3Keys() == ("AK-test", "SK-test"))
        CloudCredentials.forgetS3()
        #expect(CloudCredentials.s3Keys() == ("", ""))
    }
}
