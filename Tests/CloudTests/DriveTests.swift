import Foundation
import Platform
import Testing
@testable import Cloud

struct GoogleAuthTests {
    /// The worked example from RFC 7636, appendix B.
    @Test func theChallengeMatchesTheRFCExample() {
        #expect(GoogleAuth.pkce(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk").challenge == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    @Test func eachSignInGetsAFreshLongVerifier() {
        let a = GoogleAuth.makePKCE(), b = GoogleAuth.makePKCE()
        #expect(a.verifier != b.verifier)
        #expect(a.verifier.count >= 43 && a.verifier.allSatisfy { $0.isLetter || $0.isNumber || "-_".contains($0) })
    }

    @Test func onlyAWellFormedIDCountsAndThereIsNoneBuiltInUnderTest() {
        #expect(GoogleAuth.clientID(override: "") == nil)               // the test bundle has no built-in ID
        #expect(GoogleAuth.clientID(override: "not-an-id") == nil)
        #expect(GoogleAuth.clientID(override: " 1-a.apps.googleusercontent.com ") == "1-a.apps.googleusercontent.com")
    }

    @Test func theRedirectIsTheReversedClientID() {
        let id = "123-abc.apps.googleusercontent.com"
        #expect(GoogleAuth.redirectScheme(clientID: id) == "com.googleusercontent.apps.123-abc")
        #expect(GoogleAuth.redirectURI(clientID: id) == "com.googleusercontent.apps.123-abc:/oauthredirect")
    }

    @Test func theSignInAddressAsksForOnlyFilesTheAppMade() throws {
        let url = try #require(GoogleAuth.authorizationURL(clientID: "id.apps.googleusercontent.com", challenge: "CHAL", state: "STATE"))
        let items = Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(items["scope"] == "https://www.googleapis.com/auth/drive.file email")
        #expect(items["code_challenge_method"] == "S256" && items["code_challenge"] == "CHAL" && items["state"] == "STATE")
        #expect(items["response_type"] == "code" && items["access_type"] == "offline")
    }

    @Test func aReplyWithAnotherStateOrAnErrorIsRefused() throws {
        #expect(try GoogleAuth.code(from: URL(string: "x.y:/oauthredirect?code=C&state=S")!, expectedState: "S") == "C")
        #expect(throws: CloudError.badResponse) { try GoogleAuth.code(from: URL(string: "x.y:/oauthredirect?code=C&state=OTHER")!, expectedState: "S") }
        #expect(throws: CloudError.rejected("Sign-in was cancelled.")) { try GoogleAuth.code(from: URL(string: "x.y:/oauthredirect?error=access_denied")!, expectedState: "S") }
    }

    @Test func tokensAreReadAndErrorsExplained() throws {
        let ok = try GoogleAuth.parseTokens(json(["access_token": "A", "refresh_token": "R", "expires_in": 3599]))
        #expect(ok == GoogleAuth.Tokens(access: "A", refresh: "R", expiresIn: 3599))
        #expect(throws: CloudError.rejected("Token has been expired or revoked.")) {
            try GoogleAuth.parseTokens(json(["error": "invalid_grant", "error_description": "Token has been expired or revoked."]))
        }
        #expect(throws: CloudError.badResponse) { try GoogleAuth.parseTokens(Data("nope".utf8)) }
    }

    @Test func theTokenRequestIsAFormWithNoSecret() throws {
        let request = GoogleAuth.exchangeRequest(code: "a b&c", verifier: "V", clientID: "id.apps.googleusercontent.com")
        let body = String(data: try #require(request.httpBody), encoding: .utf8) ?? ""
        #expect(body.contains("code=a%20b%26c") && body.contains("code_verifier=V") && body.contains("grant_type=authorization_code"))
        #expect(!body.contains("client_secret"))
    }
}

struct GoogleDriveProviderTests {
    private let clientID = "123-abc.apps.googleusercontent.com"

    /// A private session on its own Keychain entries, so the real sign-in is never touched.
    private func signedIn(_ tag: String = UUID().uuidString) -> DriveSession {
        let session = DriveSession(refreshAccount: "test-refresh-\(tag)", emailAccount: "test-email-\(tag)")
        Keychain.write("REFRESH", account: "test-refresh-\(tag)")
        return session
    }

    private func cleanUp(_ session: DriveSession) async { await session.signOut() }

    /// A pretend Google: folders, ids, uploads and token refresh.
    private func google(folders: [[String: String]] = [], uploadStatuses: [Int] = [200], state: Counter = Counter()) -> FakeTransport {
        FakeTransport { request, body in
            let url = request.url?.absoluteString ?? ""
            if url.hasPrefix("https://oauth2.googleapis.com/token") { state.bump("refresh"); return (200, json(["access_token": "NEW", "expires_in": 3600])) }
            if url.contains("generateIds") { return (200, json(["ids": ["FILEID"]])) }
            if url.contains("/upload/drive/v3/files") {
                let n = state.bump("upload")
                return (uploadStatuses[min(n - 1, uploadStatuses.count - 1)], json(["id": "FILEID"]))
            }
            if url.contains("/permissions") { state.bump("permissions"); return (200, json(["id": "perm"])) }
            if url.contains("drive/v3/files?q=") || url.contains("drive/v3/files?fields=files") || url.contains("q=name") { state.bump("list"); return (200, json(["files": folders])) }
            if url.contains("drive/v3/files?fields=id") { state.bump("create"); return (200, json(["id": "FOLDERID"])) }
            return (404, Data())
        }
    }

    private func make(_ session: DriveSession, _ transport: FakeTransport, _ options: DriveOptions? = nil) -> GoogleDriveProvider {
        GoogleDriveProvider(options: options ?? DriveOptions(clientIDOverride: clientID, folderName: "CaptureDeck"), transport: transport, session: session)
    }

    @Test func uploadsIntoAFolderItCreatesAndReusesIt() async throws {
        let session = signedIn()
        defer { Task { await session.signOut() } }
        let state = Counter()
        let fake = google(state: state)
        let provider = make(session, fake)
        let one = try await provider.upload(.data(Data("pixels".utf8)), name: "2026/12/shot.png", contentType: "image/png", progress: nil)
        let two = try await provider.upload(.data(Data("pixels".utf8)), name: "shot2.png", contentType: "image/png", progress: nil)
        #expect(one.url.absoluteString == "https://drive.google.com/file/d/FILEID/view")
        #expect(two.url == one.url)
        #expect(state.value("create") == 1)    // the folder was made once
        #expect(state.value("list") == 1)      // and found in the cache the second time
        let uploads = fake.calls.filter { $0.request.url?.path.contains("/upload/") == true }
        let text = String(data: bodyData(uploads[0].body), encoding: .utf8) ?? ""
        #expect(text.contains("\"name\":\"shot.png\"") && text.contains("FOLDERID") && text.contains("\"id\":\"FILEID\"") && text.contains("pixels"))
        #expect(uploads[0].request.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("multipart/related; boundary=") == true)
        #expect(uploads[0].request.value(forHTTPHeaderField: "Authorization") == "Bearer NEW")
    }

    @Test func anExistingFolderIsUsedNotDuplicated() async throws {
        let session = signedIn()
        defer { Task { await session.signOut() } }
        let state = Counter()
        _ = try await make(session, google(folders: [["id": "EXISTING"]], state: state)).upload(.data(Data("x".utf8)), name: "a.png", contentType: "image/png", progress: nil)
        #expect(state.value("create") == 0)
    }

    @Test func aStaleTokenIsRefreshedOnceAndTheUploadRepeated() async throws {
        let session = signedIn()
        defer { Task { await session.signOut() } }
        let state = Counter()
        _ = try await make(session, google(folders: [["id": "F"]], uploadStatuses: [401, 200], state: state)).upload(.data(Data("x".utf8)), name: "a.png", contentType: "image/png", progress: nil)
        #expect(state.value("upload") == 2)
        #expect(state.value("refresh") == 2)   // once to start, once after the 401
    }

    @Test func aRetryThatFindsTheFileAlreadyThereCountsAsDone() async throws {
        let session = signedIn()
        defer { Task { await session.signOut() } }
        let link = try await make(session, google(folders: [["id": "F"]], uploadStatuses: [409])).upload(.data(Data("x".utf8)), name: "a.png", contentType: "image/png", progress: nil)
        #expect(link.url.absoluteString.contains("FILEID"))
    }

    @Test func aServerErrorIsRetriedThenSucceeds() async throws {
        let session = signedIn()
        defer { Task { await session.signOut() } }
        let state = Counter()
        _ = try await make(session, google(folders: [["id": "F"]], uploadStatuses: [503, 200], state: state)).upload(.data(Data("x".utf8)), name: "a.png", contentType: "image/png", progress: nil)
        #expect(state.value("upload") == 2)
    }

    @Test func sharingWithAnyoneIsOffUnlessAsked() async throws {
        let session = signedIn()
        defer { Task { await session.signOut() } }
        let state = Counter()
        _ = try await make(session, google(folders: [["id": "F"]], state: state)).upload(.data(Data("x".utf8)), name: "a.png", contentType: "image/png", progress: nil)
        #expect(state.value("permissions") == 0)
        _ = try await make(session, google(folders: [["id": "F"]], state: state), DriveOptions(clientIDOverride: clientID, folderName: "", anyoneWithLink: true))
            .upload(.data(Data("x".utf8)), name: "a.png", contentType: "image/png", progress: nil)
        #expect(state.value("permissions") == 1)
    }

    @Test func aLargeFileIsAssembledOnDiskAndCleanedUp() async throws {
        let session = signedIn()
        defer { Task { await session.signOut() } }
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("drive-\(UUID().uuidString).mov")
        try Data(repeating: 9, count: 2_500_000).write(to: source)
        defer { try? FileManager.default.removeItem(at: source) }
        let fake = google(folders: [["id": "F"]])
        _ = try await make(session, fake).upload(.file(source), name: "v.mov", contentType: "video/quicktime", progress: nil)
        let upload = try #require(fake.calls.first { $0.request.url?.path.contains("/upload/") == true })
        guard case .file(let temp)? = upload.body else { Issue.record("expected a file body"); return }
        #expect(temp != source)
        #expect(!FileManager.default.fileExists(atPath: temp.path))   // removed after the upload
    }

    @Test func withoutABuiltInIDOrSignInItSaysWhatToDo() async {
        let session = DriveSession(refreshAccount: "test-none-\(UUID().uuidString)", emailAccount: "test-none-e-\(UUID().uuidString)")
        await #expect(throws: CloudError.notConfigured("Google Drive is not available in this build.")) {
            _ = try await make(session, FakeTransport(), DriveOptions()).upload(.data(Data()), name: "a.png", contentType: "image/png", progress: nil)
        }
        await #expect(throws: CloudError.notConfigured("Connect Google Drive in Settings > Cloud Upload.")) {
            _ = try await make(session, FakeTransport()).upload(.data(Data()), name: "a.png", contentType: "image/png", progress: nil)
        }
    }

    @Test func aFolderLookupThatFinishesAfterSignOutIsDiscarded() async {
        let session = signedIn()
        let before = await session.currentGeneration()
        await session.signOut()
        await session.cacheFolder("OLD", for: "CaptureDeck", generation: before)
        #expect(await session.cachedFolder("CaptureDeck") == nil)
        #expect(!session.isSignedIn)
    }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var counts: [String: Int] = [:]
    @discardableResult func bump(_ key: String) -> Int { lock.lock(); defer { lock.unlock() }; counts[key, default: 0] += 1; return counts[key] ?? 0 }
    func value(_ key: String) -> Int { lock.lock(); defer { lock.unlock() }; return counts[key] ?? 0 }
}
