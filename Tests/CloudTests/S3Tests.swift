import CryptoKit
import Foundation
import Testing
@testable import Cloud

struct SigV4Tests {
    /// AWS's own published "get-vanilla" test case.
    @Test func matchesTheAWSPublishedExample() {
        let header = SigV4.authorization(
            method: "GET", path: "/", headers: ["host": "example.amazonaws.com", "x-amz-date": "20150830T123600Z"],
            payloadHash: SigV4.sha256Hex(Data()), amzDate: "20150830T123600Z", region: "us-east-1", service: "service",
            accessKey: "AKIDEXAMPLE", secretKey: "wJalrXUtnFEMI/K7MDENG+bPxRfiCYEXAMPLEKEY")
        #expect(header == "AWS4-HMAC-SHA256 Credential=AKIDEXAMPLE/20150830/us-east-1/service/aws4_request, SignedHeaders=host;x-amz-date, Signature=5fa00fa31553b73ebf1942676e86291e8372ff2a2260956d9b8aae1d763fbf31")
    }

    @Test func aFileIsHashedInPiecesToTheSameAnswerAsItsBytes() throws {
        let data = Data((0..<3_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sigv4-\(UUID().uuidString)")
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(try SigV4.sha256Hex(file: url) == SigV4.sha256Hex(data))
    }

    @Test func theDateIsInUTCAndFormattedForSigning() {
        #expect(SigV4.amzDate(fixedDate) == "20261205T101500Z")
    }
}

struct S3ProviderTests {
    private let config = S3Config(endpoint: "https://s3.example.com", region: "", bucket: "mybucket", accessKey: "AKIATEST", secretKey: "secretTEST")
    private func provider(_ config: S3Config, _ transport: FakeTransport) -> S3Provider {
        S3Provider(config: config, transport: transport, now: { fixedDate })
    }

    /// Reference value produced independently (a separate Python implementation of SigV4).
    @Test func signsAnUploadExactlyAsTheReferenceDoes() async throws {
        let fake = FakeTransport()
        let link = try await provider(config, fake).upload(.data(Data("hello world".utf8)), name: "2026/12/05/shot-abc.png", contentType: "image/png", progress: nil)
        let call = try #require(fake.calls.first)
        #expect(call.request.httpMethod == "PUT")
        #expect(call.request.url?.absoluteString == "https://s3.example.com/mybucket/2026/12/05/shot-abc.png")
        #expect(call.request.value(forHTTPHeaderField: "Authorization") ==
                "AWS4-HMAC-SHA256 Credential=AKIATEST/20261205/auto/s3/aws4_request, SignedHeaders=content-type;host;x-amz-content-sha256;x-amz-date, Signature=077172ca192e68e652c31a46fe58770bb74fc17fa02c6b688814588407eaba8e")
        #expect(call.request.value(forHTTPHeaderField: "x-amz-content-sha256") == "b94d27b9934d3e08a52e52d7da7dabfac484efe37a5380ee9088f7ace2efcde9")
        #expect(call.request.value(forHTTPHeaderField: "x-amz-acl") == nil)
        #expect(link.url.absoluteString == "https://s3.example.com/mybucket/2026/12/05/shot-abc.png")
    }

    /// A pretend server that recomputes the signature from what it received, as a real one does, and refuses a wrong one.
    @Test func aServerThatChecksTheSignatureAcceptsOurRequestAndRejectsATamperedOne() async throws {
        let secret = "secretTEST"
        let server = FakeTransport { request, body in
            let headers = ["host": request.url?.host ?? "", "x-amz-content-sha256": request.value(forHTTPHeaderField: "x-amz-content-sha256") ?? "",
                           "x-amz-date": request.value(forHTTPHeaderField: "x-amz-date") ?? "", "content-type": request.value(forHTTPHeaderField: "Content-Type") ?? ""]
            let expected = SigV4.authorization(method: request.httpMethod ?? "", path: request.url?.path ?? "", headers: headers,
                                               payloadHash: SigV4.sha256Hex(bodyData(body)), amzDate: headers["x-amz-date"] ?? "", region: "auto",
                                               service: "s3", accessKey: "AKIATEST", secretKey: secret)
            return request.value(forHTTPHeaderField: "Authorization") == expected ? (200, Data()) : (403, Data("<Error><Message>The request signature we calculated does not match.</Message></Error>".utf8))
        }
        _ = try await provider(config, server).upload(.data(Data("pixels".utf8)), name: "a/b.png", contentType: "image/png", progress: nil)

        var wrong = config
        wrong.secretKey = "not-the-secret"
        await #expect(throws: CloudError.rejected("The request signature we calculated does not match.")) {
            _ = try await provider(wrong, server).upload(.data(Data("pixels".utf8)), name: "a/b.png", contentType: "image/png", progress: nil)
        }
    }

    @Test func publicReadAddsASignedAclHeader() async throws {
        var open = config
        open.publicRead = true
        let fake = FakeTransport()
        _ = try await provider(open, fake).upload(.data(Data("x".utf8)), name: "x.png", contentType: "image/png", progress: nil)
        let request = try #require(fake.calls.first?.request)
        #expect(request.value(forHTTPHeaderField: "x-amz-acl") == "public-read")
        #expect(request.value(forHTTPHeaderField: "Authorization")?.contains("x-amz-acl") == true)
    }

    @Test func aFileIsStreamedAndSpacesInTheNameBecomeUnderscores() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("s3-\(UUID().uuidString).mov")
        try Data(repeating: 7, count: 1_500_000).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let fake = FakeTransport()
        let link = try await provider(config, fake).upload(.file(url), name: "My Video.mov", contentType: "video/quicktime", progress: nil)
        guard case .file(let sent)? = fake.calls.first?.body else { Issue.record("expected a file body"); return }
        #expect(sent == url)
        #expect(link.url.lastPathComponent == "My_Video.mov")
    }

    @Test func aPublicAddressReplacesTheUploadAddressInTheLink() async throws {
        var cdn = config
        cdn.publicURLBase = "https://cdn.example.org/files/"
        let link = try await provider(cdn, FakeTransport()).upload(.data(Data("x".utf8)), name: "2026/12/shot one.png", contentType: "image/png", progress: nil)
        #expect(link.url.absoluteString == "https://cdn.example.org/files/2026/12/shot_one.png")
    }

    @Test func aServiceExplanationIsPassedOnInPlainWords() async {
        let fake = FakeTransport { _, _ in (403, Data("<Error><Code>AccessDenied</Code><Message>Access Denied</Message></Error>".utf8)) }
        await #expect(throws: CloudError.rejected("Access Denied")) {
            _ = try await provider(config, fake).upload(.data(Data("x".utf8)), name: "x.png", contentType: "image/png", progress: nil)
        }
        let silent = FakeTransport { _, _ in (404, Data()) }
        await #expect(throws: CloudError.rejected("The bucket or address was not found (HTTP 404).")) {
            _ = try await provider(config, silent).upload(.data(Data("x".utf8)), name: "x.png", contentType: "image/png", progress: nil)
        }
    }

    @Test func missingOrBadSettingsSayWhatToFix() async {
        for (change, expected) in [
            ({ (c: inout S3Config) in c.endpoint = "" }, "Enter the S3 endpoint"),
            ({ (c: inout S3Config) in c.bucket = " " }, "Enter the bucket name."),
            ({ (c: inout S3Config) in c.secretKey = "" }, "Enter the access key and secret key."),
            ({ (c: inout S3Config) in c.endpoint = "ftp://s3.example.com" }, "The endpoint must be a web address"),
            ({ (c: inout S3Config) in c.endpoint = "https://user:pw@s3.example.com" }, "The endpoint must be a web address"),
        ] as [((inout S3Config) -> Void, String)] {
            var bad = config
            change(&bad)
            do {
                _ = try await provider(bad, FakeTransport()).upload(.data(Data()), name: "x.png", contentType: "image/png", progress: nil)
                Issue.record("expected an error mentioning \(expected)")
            } catch let CloudError.notConfigured(text) {
                #expect(text.hasPrefix(expected))
            } catch {
                Issue.record("wrong error \(error)")
            }
        }
    }

    @Test func aPathInTheEndpointAndAPortAreKept() async throws {
        var local = config
        local.endpoint = "http://localhost:9000/minio/"
        let fake = FakeTransport()
        _ = try await provider(local, fake).upload(.data(Data("x".utf8)), name: "x.png", contentType: "image/png", progress: nil)
        #expect(fake.calls.first?.request.url?.absoluteString == "http://localhost:9000/minio/mybucket/x.png")
    }

    @Test func testingTheConnectionWritesThenRemovesAFile() async throws {
        let fake = FakeTransport()
        try await provider(config, fake).testConnection()
        #expect(fake.calls.map(\.request.httpMethod) == ["PUT", "DELETE"])
        #expect(fake.calls[0].request.url == fake.calls[1].request.url)
    }
}
