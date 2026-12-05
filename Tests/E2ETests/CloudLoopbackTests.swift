import CoreGraphics
import CoreModels
import Darwin
import Foundation
import Platform
import Testing
@testable import Cloud

/// End to end through the real network code (URLSession, streaming, progress) against a server in this process.
@Suite(.serialized) struct CloudLoopbackTests {
    private func config(port: UInt16, secret: String = "loopbackSECRET") -> S3Config {
        S3Config(endpoint: "http://127.0.0.1:\(port)", region: "us-east-1", bucket: "shots", accessKey: "AKLOOP", secretKey: secret)
    }

    private func picture() -> CapturedImage {
        let ctx = CGContext(data: nil, width: 120, height: 80, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 0.9, green: 0.3, blue: 0.2, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 120, height: 80))
        return CapturedImage(cgImage: ctx.makeImage()!, scale: 2)
    }

    @Test func aPictureReachesAServerThatChecksTheSignatureAndTheBody() async throws {
        let server = LoopbackS3Server(accessKey: "AKLOOP", secretKey: "loopbackSECRET")
        let port = try await server.start()
        defer { server.stop() }
        let settings = CloudSettings(destination: .s3, nameTemplate: "{yyyy}/{MM}/{app}-{random}", format: .jpeg, quality: 0.7, s3: config(port: port))
        let link = try await CloudUploader.upload(picture(), settings: settings, saveFormat: .png, saveQuality: 1,
                                                  context: NamingContext(app: "Notes", random: { "e2e12345" }))
        let request = try #require(server.received.first)
        #expect(request.method == "PUT")
        #expect(request.signatureValid)
        #expect(request.hashHeaderMatchesBody)
        #expect(request.path.hasPrefix("/shots/") && request.path.hasSuffix("/Notes-e2e12345.jpg"))
        #expect(request.headers["content-type"] == "image/jpeg")
        #expect(request.bodyBytes > 100)
        #expect(link.url.absoluteString == "http://127.0.0.1:\(port)\(request.path)")
    }

    @Test func aWrongSecretIsRefusedWithTheServersOwnExplanation() async throws {
        let server = LoopbackS3Server(accessKey: "AKLOOP", secretKey: "loopbackSECRET")
        let port = try await server.start()
        defer { server.stop() }
        let settings = CloudSettings(destination: .s3, s3: config(port: port, secret: "wrong"))
        await #expect(throws: CloudError.rejected("The request signature we calculated does not match the signature you provided.")) {
            _ = try await CloudUploader.upload(picture(), settings: settings, saveFormat: .png, saveQuality: 1)
        }
    }

    @Test func nothingListeningMeansANetworkMessageNotACrash() async {
        let settings = CloudSettings(destination: .s3, s3: config(port: 1))
        await #expect(throws: CloudError.network) {
            _ = try await CloudUploader.upload(picture(), settings: settings, saveFormat: .png, saveQuality: 1)
        }
    }

    @Test func aLargeFileIsStreamedWithFlatMemoryAndReportsProgress() async throws {
        let server = LoopbackS3Server(accessKey: "AKLOOP", secretKey: "loopbackSECRET")
        let port = try await server.start()
        defer { server.stop() }
        let size = 300 * 1024 * 1024
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("e2e-\(UUID().uuidString).mov")
        FileManager.default.createFile(atPath: file.path, contents: nil)
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: UInt64(size))      // a sparse file: reads as zeros, costs no disk
        try handle.close()
        defer { try? FileManager.default.removeItem(at: file) }

        let probe = MemoryProbe()
        probe.start()
        let progress = ProgressLog()
        let link = try await S3Provider(config: config(port: port)).upload(.file(file), name: "big/video.mov", contentType: "video/quicktime") { progress.add($0) }
        let growth = probe.stop()

        let request = try #require(server.received.first)
        #expect(request.bodyBytes == size)
        #expect(request.signatureValid && request.hashHeaderMatchesBody)
        #expect(link.url.path == "/shots/big/video.mov")
        #expect(growth < 100 * 1024 * 1024, "memory grew by \(growth / 1_048_576) MB while sending 300 MB")
        let values = progress.values
        #expect(values == values.sorted() && (values.last ?? 0) > 0.99, "progress \(values.count) reports, last \(values.last ?? -1)")
    }

    @Test func testingAConnectionLeavesNothingBehindOnTheServer() async throws {
        let server = LoopbackS3Server(accessKey: "AKLOOP", secretKey: "loopbackSECRET")
        let port = try await server.start()
        defer { server.stop() }
        try await S3Provider(config: config(port: port)).testConnection()
        let methods = server.received.map(\.method)
        #expect(methods == ["PUT", "DELETE"])
        let allValid = server.received.allSatisfy { $0.signatureValid }
        #expect(allValid)
    }
}

final class ProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var all: [Double] = []
    func add(_ v: Double) { lock.withLock { all.append(v) } }
    var values: [Double] { lock.withLock { all } }
}

/// Watches the test process's memory while something runs, and reports the most it grew by.
final class MemoryProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var baseline: UInt64 = 0
    private var peak: UInt64 = 0
    private var running = false

    private static func resident() -> UInt64 {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count) } }
        return result == KERN_SUCCESS ? info.resident_size : 0
    }

    func start() {
        lock.withLock { baseline = Self.resident(); peak = baseline; running = true }
        Thread.detachNewThread { [self] in
            while lock.withLock({ running }) {
                let now = Self.resident()
                lock.withLock { peak = max(peak, now) }
                usleep(10_000)
            }
        }
    }

    /// Bytes the process grew by at its highest point.
    func stop() -> UInt64 {
        lock.withLock { running = false; let now = Self.resident(); peak = max(peak, now); return peak > baseline ? peak - baseline : 0 }
    }
}
