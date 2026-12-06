import CryptoKit
import Foundation

/// The parts of Google sign-in that need no window: the one-time code (PKCE), the addresses and the token requests.
/// No client secret is used. Google's "installed app" client sign-in proves itself with a fresh random code each time.
public enum GoogleAuth {
    public static let scope = "https://www.googleapis.com/auth/drive.file email"
    static let authorizeURL = "https://accounts.google.com/o/oauth2/v2/auth"
    static let tokenURL = URL(string: "https://oauth2.googleapis.com/token")!

    /// True when this build can sign in to Google: an ID is built in (or set by a fork through the hidden `cloud.drive.clientID` default).
    public static var isAvailable: Bool { clientID(override: UserDefaults.standard.string(forKey: "cloud.drive.clientID") ?? "") != nil }

    /// The client ID this build signs in with: the one built into the app. A fork can override it with the hidden `cloud.drive.clientID` default; there is no setting for it.
    public static func clientID(override: String) -> String? {
        let trimmed = override.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasSuffix(".apps.googleusercontent.com") { return trimmed }
        let builtIn = (Bundle.main.object(forInfoDictionaryKey: "CaptureDeckGoogleClientID") as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let builtIn, !builtIn.isEmpty, builtIn.hasSuffix(".apps.googleusercontent.com") else { return nil }
        return builtIn
    }

    /// `123-abc.apps.googleusercontent.com` -> `com.googleusercontent.apps.123-abc`, the scheme Google sends the browser back to.
    public static func redirectScheme(clientID: String) -> String {
        clientID.split(separator: ".").reversed().joined(separator: ".")
    }

    public static func redirectURI(clientID: String) -> String { "\(redirectScheme(clientID: clientID)):/oauthredirect" }

    public struct PKCE: Sendable, Equatable {
        public let verifier: String
        public let challenge: String
    }

    public static func makePKCE() -> PKCE {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if status != errSecSuccess { bytes = (0..<32).map { _ in UInt8.random(in: 0...255) } }
        return pkce(verifier: base64URL(Data(bytes)))
    }

    /// The challenge that goes with a verifier (S256).
    public static func pkce(verifier: String) -> PKCE {
        PKCE(verifier: verifier, challenge: base64URL(Data(SHA256.hash(data: Data(verifier.utf8)))))
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    public static func authorizationURL(clientID: String, challenge: String, state: String) -> URL? {
        var components = URLComponents(string: authorizeURL)
        components?.queryItems = [
            .init(name: "client_id", value: clientID), .init(name: "redirect_uri", value: redirectURI(clientID: clientID)),
            .init(name: "response_type", value: "code"), .init(name: "scope", value: scope),
            .init(name: "code_challenge", value: challenge), .init(name: "code_challenge_method", value: "S256"),
            .init(name: "state", value: state), .init(name: "access_type", value: "offline"), .init(name: "prompt", value: "consent"),
        ]
        return components?.url
    }

    /// The code Google put in the address it sent the browser back to, if `state` matches.
    public static func code(from callback: URL, expectedState: String) throws -> String {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        if let error = value("error") { throw CloudError.rejected(error == "access_denied" ? "Sign-in was cancelled." : "Google said: \(error)") }
        guard value("state") == expectedState, let code = value("code"), !code.isEmpty else { throw CloudError.badResponse }
        return code
    }

    static func form(_ pairs: [(String, String)]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return Data(pairs.map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0.1)" }.joined(separator: "&").utf8)
    }

    static func tokenRequest(_ pairs: [(String, String)]) -> URLRequest {
        var request = URLRequest(url: tokenURL, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = form(pairs)
        return request
    }

    public static func exchangeRequest(code: String, verifier: String, clientID: String) -> URLRequest {
        tokenRequest([("code", code), ("code_verifier", verifier), ("client_id", clientID), ("redirect_uri", redirectURI(clientID: clientID)),
                      ("grant_type", "authorization_code")])
    }

    public static func refreshRequest(refreshToken: String, clientID: String) -> URLRequest {
        tokenRequest([("refresh_token", refreshToken), ("client_id", clientID), ("grant_type", "refresh_token")])
    }

    public struct Tokens: Sendable, Equatable {
        public let access: String
        public let refresh: String?
        public let expiresIn: TimeInterval
    }

    public static func parseTokens(_ data: Data) throws -> Tokens {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw CloudError.badResponse }
        if let error = json["error"] as? String {
            throw CloudError.rejected((json["error_description"] as? String) ?? "Google said: \(error)")
        }
        guard let access = json["access_token"] as? String else { throw CloudError.badResponse }
        return Tokens(access: access, refresh: json["refresh_token"] as? String, expiresIn: (json["expires_in"] as? Double) ?? 3600)
    }
}
