import Foundation
import Platform

/// How Drive uploads are filed.
public struct DriveOptions: Sendable, Equatable {
    public var clientIDOverride: String
    /// Uploads go into this folder (created if it does not exist).
    public var folderName: String
    /// Let anyone with the link view the file. Off keeps uploads private.
    public var anyoneWithLink: Bool

    public init(clientIDOverride: String = "", folderName: String = "CaptureDeck", anyoneWithLink: Bool = false) {
        self.clientIDOverride = clientIDOverride
        self.folderName = folderName
        self.anyoneWithLink = anyoneWithLink
    }
}

/// The signed-in state, shared by every upload so a token is refreshed once and a folder is looked up once.
/// A "generation" number guards against a slow answer arriving after the user signed out.
public actor DriveSession {
    public static let shared = DriveSession()

    /// Keychain entries for the sign-in. Tests use their own, so they never touch the real one.
    private let refreshAccount: String
    private let emailAccount: String

    public init(refreshAccount: String = "gdrive-refresh-token", emailAccount: String = "gdrive-email") {
        self.refreshAccount = refreshAccount
        self.emailAccount = emailAccount
    }

    private var accessToken: String?
    private var expiry = Date.distantPast
    private var generation = UUID()
    private var folderIDs: [String: String] = [:]
    private var refreshing: Task<String, Error>?

    public nonisolated var isSignedIn: Bool { Keychain.read(refreshAccount) != nil }
    public nonisolated var email: String? { Keychain.read(emailAccount) }

    /// Stores what sign-in returned. Called by the sign-in window code.
    public func adopt(tokens: GoogleAuth.Tokens, email: String?, now: Date = Date()) {
        generation = UUID()
        folderIDs = [:]
        accessToken = tokens.access
        expiry = now.addingTimeInterval(tokens.expiresIn - 60)
        if let refresh = tokens.refresh { Keychain.write(refresh, account: refreshAccount) }
        if let email { Keychain.write(email, account: emailAccount) }
    }

    public func signOut() {
        generation = UUID()
        accessToken = nil
        expiry = .distantPast
        folderIDs = [:]
        refreshing?.cancel()
        refreshing = nil
        Keychain.delete(refreshAccount)
        Keychain.delete(emailAccount)
    }

    func currentGeneration() -> UUID { generation }

    func cachedFolder(_ name: String) -> String? { folderIDs[name] }
    func cacheFolder(_ id: String?, for name: String, generation expected: UUID) {
        guard expected == generation else { return }
        folderIDs[name] = id
    }

    /// A valid access token, refreshing it (once, even for concurrent uploads) when it is about to expire.
    func token(clientID: String, transport: any CloudTransport, now: Date = Date(), forceRefresh: Bool = false) async throws -> String {
        if !forceRefresh, let accessToken, now < expiry { return accessToken }
        if let refreshing { return try await refreshing.value }
        guard let refresh = Keychain.read(refreshAccount) else { throw CloudError.notConfigured("Sign in to Google Drive in Settings > Cloud Upload.") }
        let started = generation
        let task = Task<String, Error> {
            let (data, response) = try await transport.send(GoogleAuth.refreshRequest(refreshToken: refresh, clientID: clientID), body: nil, progress: nil)
            if response.statusCode == 400 || response.statusCode == 401 {
                throw CloudError.notConfigured("Google sign-in expired. Sign in again in Settings > Cloud Upload.")
            }
            guard (200..<300).contains(response.statusCode) else { throw CloudError.rejected("Google answered HTTP \(response.statusCode).") }
            return try GoogleAuth.parseTokens(data).access
        }
        refreshing = task
        defer { refreshing = nil }
        let token = try await task.value
        guard started == generation else { throw CloudError.cancelled }
        accessToken = token
        expiry = now.addingTimeInterval(3300)
        return token
    }
}

/// Uploads to the user's Google Drive, into one folder, with a retry that cannot create a duplicate.
public struct GoogleDriveProvider: CloudProvider {
    private let options: DriveOptions
    private let transport: any CloudTransport
    private let session: DriveSession

    public var displayName: String { "Google Drive" }

    public init(options: DriveOptions, transport: any CloudTransport = URLSessionCloudTransport(), session: DriveSession = .shared) {
        self.options = options
        self.transport = transport
        self.session = session
    }

    public func upload(_ payload: UploadPayload, name: String, contentType: String, progress: (@Sendable (Double) -> Void)?) async throws -> CloudLink {
        guard let clientID = GoogleAuth.clientID(override: options.clientIDOverride) else {
            throw CloudError.notConfigured("Google Drive needs a client ID. Add one in Settings > Cloud Upload.")
        }
        let generation = await session.currentGeneration()
        let fileName = String(name.split(separator: "/").last ?? Substring(name))
        let folder = try await folderID(clientID: clientID, generation: generation)
        let id = try await newFileID(clientID: clientID)

        var lastError: CloudError = .network
        for attempt in 0..<3 {
            if attempt > 0 { try await Task.sleep(nanoseconds: UInt64(attempt) * 1_000_000_000) }
            do {
                let link = try await send(payload, id: id, name: fileName, contentType: contentType, folder: folder, clientID: clientID, progress: progress)
                if options.anyoneWithLink { try await share(id, clientID: clientID) }
                guard await session.currentGeneration() == generation else { throw CloudError.cancelled }
                return link
            } catch let error as CloudError {
                lastError = error
                if error == .network || error == .badResponse { continue }
                if case .rejected(let why) = error, why.hasPrefix("HTTP 5") { continue }
                throw error
            }
        }
        throw lastError
    }

    // MARK: Steps

    private func authorized(_ url: URL, method: String = "GET", clientID: String, refresh: Bool = false) async throws -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 300)
        request.httpMethod = method
        request.setValue("Bearer \(try await session.token(clientID: clientID, transport: transport, forceRefresh: refresh))", forHTTPHeaderField: "Authorization")
        return request
    }

    /// Sends a request, and if Google says the token is stale, refreshes it and sends it once more.
    private func call(_ build: (Bool) async throws -> URLRequest, body: UploadPayload? = nil, progress: (@Sendable (Double) -> Void)? = nil) async throws -> (Data, HTTPURLResponse) {
        var (data, response) = try await transport.send(try await build(false), body: body, progress: progress)
        if response.statusCode == 401 { (data, response) = try await transport.send(try await build(true), body: body, progress: progress) }
        return (data, response)
    }

    private func folderID(clientID: String, generation: UUID) async throws -> String? {
        let name = options.folderName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return nil }
        if let cached = await session.cachedFolder(name) { return cached }
        var query = URLComponents(string: "https://www.googleapis.com/drive/v3/files")!
        let escaped = name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'")
        query.queryItems = [.init(name: "q", value: "name='\(escaped)' and mimeType='application/vnd.google-apps.folder' and trashed=false"),
                            .init(name: "fields", value: "files(id)"), .init(name: "spaces", value: "drive")]
        let (data, response) = try await call { try await authorized(query.url!, clientID: clientID, refresh: $0) }
        guard (200..<300).contains(response.statusCode) else { throw CloudError.rejected(Self.errorText(data, status: response.statusCode)) }
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let id = ((json["files"] as? [[String: Any]])?.first)?["id"] as? String {
            await session.cacheFolder(id, for: name, generation: generation)
            return id
        }
        let metadata = try JSONSerialization.data(withJSONObject: ["name": name, "mimeType": "application/vnd.google-apps.folder"])
        let (made, madeResponse) = try await call({ refresh in
            var request = try await authorized(URL(string: "https://www.googleapis.com/drive/v3/files?fields=id")!, method: "POST", clientID: clientID, refresh: refresh)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            return request
        }, body: .data(metadata))
        guard (200..<300).contains(madeResponse.statusCode) else { throw CloudError.rejected(Self.errorText(made, status: madeResponse.statusCode)) }
        guard let json = try? JSONSerialization.jsonObject(with: made) as? [String: Any], let id = json["id"] as? String else { throw CloudError.badResponse }
        await session.cacheFolder(id, for: name, generation: generation)
        return id
    }

    /// A file ID chosen in advance, so repeating a failed upload overwrites nothing and creates no duplicate.
    private func newFileID(clientID: String) async throws -> String {
        let url = URL(string: "https://www.googleapis.com/drive/v3/files/generateIds?count=1&space=drive")!
        let (data, response) = try await call { try await authorized(url, clientID: clientID, refresh: $0) }
        guard (200..<300).contains(response.statusCode) else { throw CloudError.rejected(Self.errorText(data, status: response.statusCode)) }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let id = (json["ids"] as? [String])?.first else { throw CloudError.badResponse }
        return id
    }

    private func send(_ payload: UploadPayload, id: String, name: String, contentType: String, folder: String?, clientID: String,
                      progress: (@Sendable (Double) -> Void)?) async throws -> CloudLink {
        let body = try Self.multipartBody(payload, id: id, name: name, contentType: contentType, folder: folder)
        defer { if case .file(let url) = body.payload { try? FileManager.default.removeItem(at: url) } }
        let url = URL(string: "https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart&fields=id")!
        let (data, response) = try await call({ refresh in
            var request = try await authorized(url, method: "POST", clientID: clientID, refresh: refresh)
            request.setValue("multipart/related; boundary=\(body.boundary)", forHTTPHeaderField: "Content-Type")
            return request
        }, body: body.payload, progress: progress)
        if response.statusCode == 409 { return Self.link(id) }
        guard (200..<300).contains(response.statusCode) else {
            let text = Self.errorText(data, status: response.statusCode)
            throw CloudError.rejected(response.statusCode >= 500 ? "HTTP \(response.statusCode): \(text)" : text)
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let made = json["id"] as? String else { throw CloudError.badResponse }
        return Self.link(made)
    }

    private func share(_ id: String, clientID: String) async throws {
        let url = URL(string: "https://www.googleapis.com/drive/v3/files/\(id)/permissions")!
        let body = try JSONSerialization.data(withJSONObject: ["role": "reader", "type": "anyone"])
        let (data, response) = try await call({ refresh in
            var request = try await authorized(url, method: "POST", clientID: clientID, refresh: refresh)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            return request
        }, body: .data(body))
        guard (200..<300).contains(response.statusCode) else { throw CloudError.rejected(Self.errorText(data, status: response.statusCode)) }
    }

    // MARK: Pieces

    static func link(_ id: String) -> CloudLink { CloudLink(url: URL(string: "https://drive.google.com/file/d/\(id)/view")!) }

    struct Body { let boundary: String; let payload: UploadPayload }

    /// multipart/related: a JSON part (id, name, folder) then the file. A file is assembled on disk in pieces, never in memory.
    static func multipartBody(_ payload: UploadPayload, id: String, name: String, contentType: String, folder: String?) throws -> Body {
        let boundary = "capturedeck-\(UUID().uuidString)"
        var metadata: [String: Any] = ["id": id, "name": name]
        if let folder { metadata["parents"] = [folder] }
        let json = try JSONSerialization.data(withJSONObject: metadata)
        let head = Data("--\(boundary)\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n".utf8) + json
            + Data("\r\n--\(boundary)\r\nContent-Type: \(contentType)\r\n\r\n".utf8)
        let tail = Data("\r\n--\(boundary)--\r\n".utf8)
        switch payload {
        case .data(let data):
            return Body(boundary: boundary, payload: .data(head + data + tail))
        case .file(let source):
            let target = FileManager.default.temporaryDirectory.appendingPathComponent("capturedeck-upload-\(UUID().uuidString)")
            guard FileManager.default.createFile(atPath: target.path, contents: nil) else { throw CloudError.rejected("A temporary file could not be created.") }
            let out = try FileHandle(forWritingTo: target)
            defer { try? out.close() }
            try out.write(contentsOf: head)
            try FileStream.read(source) { try out.write(contentsOf: Data(bytes: $0.baseAddress!, count: $0.count)) }
            try out.write(contentsOf: tail)
            return Body(boundary: boundary, payload: .file(target))
        }
    }

    static func errorText(_ data: Data, status: Int) -> String {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let message = (json["error"] as? [String: Any])?["message"] as? String { return message }
        return "Google Drive answered HTTP \(status)."
    }
}
