import Foundation

/// Everything needed to reach an S3-compatible bucket: AWS S3, Cloudflare R2, MinIO, DigitalOcean Spaces, Backblaze B2 and others.
public struct S3Config: Sendable, Equatable {
    public var endpoint: String
    /// Empty means `auto`, which suits Cloudflare R2.
    public var region: String
    public var bucket: String
    public var accessKey: String
    public var secretKey: String
    /// Send `x-amz-acl: public-read`, so the link works for anyone. Not every service allows it.
    public var publicRead: Bool
    /// Where files are served from (a CDN or R2 public domain). Empty uses the upload address.
    public var publicURLBase: String

    public init(endpoint: String = "", region: String = "", bucket: String = "", accessKey: String = "", secretKey: String = "",
                publicRead: Bool = false, publicURLBase: String = "") {
        self.endpoint = endpoint
        self.region = region
        self.bucket = bucket
        self.accessKey = accessKey
        self.secretKey = secretKey
        self.publicRead = publicRead
        self.publicURLBase = publicURLBase
    }

    var effectiveRegion: String { region.trimmingCharacters(in: .whitespaces).isEmpty ? "auto" : region.trimmingCharacters(in: .whitespaces) }
}

/// Uploads with one signed PUT. The file body is streamed from disk and its hash is computed in pieces.
public struct S3Provider: CloudProvider {
    public let config: S3Config
    private let transport: any CloudTransport
    private let now: @Sendable () -> Date

    public var displayName: String { "S3" }

    public init(config: S3Config, transport: any CloudTransport = URLSessionCloudTransport(), now: @escaping @Sendable () -> Date = { Date() }) {
        self.config = config
        self.transport = transport
        self.now = now
    }

    // MARK: Addresses

    /// Checks the settings are complete and sensible, and says what is missing in plain words.
    public func validate() throws {
        guard !config.endpoint.trimmingCharacters(in: .whitespaces).isEmpty else { throw CloudError.notConfigured("Enter the S3 endpoint, such as https://s3.amazonaws.com.") }
        guard !config.bucket.trimmingCharacters(in: .whitespaces).isEmpty else { throw CloudError.notConfigured("Enter the bucket name.") }
        guard !config.accessKey.isEmpty, !config.secretKey.isEmpty else { throw CloudError.notConfigured("Enter the access key and secret key.") }
        _ = try Self.baseURL(config.endpoint)
    }

    static func baseURL(_ endpoint: String) throws -> URL {
        guard let url = URL(string: endpoint.trimmingCharacters(in: .whitespaces)),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil
        else { throw CloudError.notConfigured("The endpoint must be a web address such as https://s3.amazonaws.com, without a login or query.") }
        return url
    }

    /// Percent-encodes a path, keeping `/`. Only letters, digits and `-._~` stay as they are.
    static func encodePath(_ path: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~/")
        return path.addingPercentEncoding(withAllowedCharacters: allowed) ?? path
    }

    /// The signed path (`/bucket/key`, after any path in the endpoint) and the full URL for a key.
    func location(for key: String) throws -> (path: String, url: URL, host: String) {
        let base = try Self.baseURL(config.endpoint)
        var basePath = base.path
        while basePath.hasSuffix("/") { basePath.removeLast() }
        let bucket = config.bucket.trimmingCharacters(in: .whitespaces)
        let cleanKey = key.split(separator: "/", omittingEmptySubsequences: true).joined(separator: "/")
        let path = Self.encodePath("\(basePath)/\(bucket)/\(cleanKey)")
        var components = URLComponents()
        components.scheme = base.scheme
        components.host = base.host
        components.port = base.port
        components.percentEncodedPath = path
        guard let url = components.url else { throw CloudError.notConfigured("The endpoint is not a valid address.") }
        let host = base.port.map { "\(base.host ?? ""):\($0)" } ?? (base.host ?? "")
        return (path, url, host)
    }

    /// The link to hand back for an uploaded key.
    func publicLink(for key: String, uploadedTo url: URL) -> URL {
        let base = config.publicURLBase.trimmingCharacters(in: .whitespaces)
        guard !base.isEmpty, var components = URLComponents(string: base) else { return url }
        var path = components.percentEncodedPath
        while path.hasSuffix("/") { path.removeLast() }
        components.percentEncodedPath = path + "/" + Self.encodePath(key.split(separator: "/", omittingEmptySubsequences: true).joined(separator: "/"))
        return components.url ?? url
    }

    // MARK: Requests

    func signedRequest(method: String, key: String, payloadHash: String, contentType: String?) throws -> (request: URLRequest, url: URL) {
        let place = try location(for: key)
        let stamp = SigV4.amzDate(now())
        var headers = ["host": place.host, "x-amz-content-sha256": payloadHash, "x-amz-date": stamp]
        if let contentType { headers["content-type"] = contentType }
        if config.publicRead, method == "PUT" { headers["x-amz-acl"] = "public-read" }
        let authorization = SigV4.authorization(method: method, path: place.path, headers: headers, payloadHash: payloadHash, amzDate: stamp,
                                                region: config.effectiveRegion, service: "s3", accessKey: config.accessKey, secretKey: config.secretKey)
        var request = URLRequest(url: place.url, timeoutInterval: 300)
        request.httpMethod = method
        for (name, value) in headers where name != "host" { request.setValue(value, forHTTPHeaderField: name) }
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        return (request, place.url)
    }

    // MARK: CloudProvider

    public func upload(_ payload: UploadPayload, name: String, contentType: String, progress: (@Sendable (Double) -> Void)?) async throws -> CloudLink {
        try validate()
        let hash: String
        switch payload {
        case .data(let data): hash = SigV4.sha256Hex(data)
        case .file(let url):
            do { hash = try SigV4.sha256Hex(file: url) } catch { throw CloudError.rejected("The file could not be read.") }
        }
        let key = name.replacingOccurrences(of: " ", with: "_")
        let (request, url) = try signedRequest(method: "PUT", key: key, payloadHash: hash, contentType: contentType)
        let (data, response) = try await transport.send(request, body: payload, progress: progress)
        guard (200..<300).contains(response.statusCode) else { throw CloudError.rejected(Self.errorText(data, status: response.statusCode)) }
        return CloudLink(url: publicLink(for: key, uploadedTo: url))
    }

    /// Writes and removes a tiny file, so a wrong key, bucket or region shows up before a real upload does.
    public func testConnection() async throws {
        try validate()
        let key = ".capturedeck-test-\(UUID().uuidString.prefix(8).lowercased())"
        let body = Data("ok".utf8)
        let put = try signedRequest(method: "PUT", key: key, payloadHash: SigV4.sha256Hex(body), contentType: "text/plain")
        let (putData, putResponse) = try await transport.send(put.request, body: .data(body), progress: nil)
        guard (200..<300).contains(putResponse.statusCode) else { throw CloudError.rejected(Self.errorText(putData, status: putResponse.statusCode)) }
        let delete = try signedRequest(method: "DELETE", key: key, payloadHash: SigV4.sha256Hex(Data()), contentType: nil)
        _ = try? await transport.send(delete.request, body: nil, progress: nil)
    }

    /// S3 explains errors in XML: `<Message>...</Message>`.
    static func errorText(_ data: Data, status: Int) -> String {
        if let text = String(data: data, encoding: .utf8),
           let open = text.range(of: "<Message>"), let close = text.range(of: "</Message>", range: open.upperBound..<text.endIndex) {
            return String(text[open.upperBound..<close.lowerBound])
        }
        switch status {
        case 401, 403: return "The service refused the keys (HTTP \(status)). Check the access key, secret key, region and bucket."
        case 404: return "The bucket or address was not found (HTTP 404)."
        default: return "The service answered HTTP \(status)."
        }
    }
}
