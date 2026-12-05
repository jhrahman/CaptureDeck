import AppKit
import AuthenticationServices
import Foundation

/// Opens Google's sign-in in the system browser sheet and stores the result. Only runs when the user presses "Sign in".
@MainActor
public enum GoogleSignIn {
    private static var active: (session: ASWebAuthenticationSession, presenter: Presenter)?

    public static func run(clientIDOverride: String, transport: any CloudTransport = URLSessionCloudTransport()) async throws {
        guard let clientID = GoogleAuth.clientID(override: clientIDOverride) else {
            throw CloudError.notConfigured("Google Drive needs a client ID. Paste one in Settings > Cloud Upload.")
        }
        let pkce = GoogleAuth.makePKCE()
        let state = UUID().uuidString
        guard let url = GoogleAuth.authorizationURL(clientID: clientID, challenge: pkce.challenge, state: state) else { throw CloudError.badResponse }

        let callback: URL = try await withCheckedThrowingContinuation { continuation in
            let presenter = Presenter()
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: GoogleAuth.redirectScheme(clientID: clientID)) { url, error in
                if let url {
                    continuation.resume(returning: url)
                } else if let error = error as? ASWebAuthenticationSessionError, error.code == .canceledLogin {
                    continuation.resume(throwing: CloudError.cancelled)
                } else {
                    continuation.resume(throwing: CloudError.network)
                }
            }
            session.presentationContextProvider = presenter
            active = (session, presenter)
            if !session.start() { continuation.resume(throwing: CloudError.rejected("The sign-in window could not be opened.")) }
        }
        active = nil

        let code = try GoogleAuth.code(from: callback, expectedState: state)
        let (data, response) = try await transport.send(GoogleAuth.exchangeRequest(code: code, verifier: pkce.verifier, clientID: clientID), body: nil, progress: nil)
        guard (200..<300).contains(response.statusCode) else { throw CloudError.rejected(GoogleDriveProvider.errorText(data, status: response.statusCode)) }
        let tokens = try GoogleAuth.parseTokens(data)
        guard tokens.refresh != nil else { throw CloudError.rejected("Google did not allow lasting access. Try signing in again.") }

        var email: String?
        var request = URLRequest(url: URL(string: "https://www.googleapis.com/oauth2/v3/userinfo")!, timeoutInterval: 30)
        request.setValue("Bearer \(tokens.access)", forHTTPHeaderField: "Authorization")
        if let (info, reply) = try? await transport.send(request, body: nil, progress: nil), (200..<300).contains(reply.statusCode),
           let json = try? JSONSerialization.jsonObject(with: info) as? [String: Any] { email = json["email"] as? String }
        await DriveSession.shared.adopt(tokens: tokens, email: email)
    }

    private final class Presenter: NSObject, ASWebAuthenticationPresentationContextProviding {
        func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
            NSApp.keyWindow ?? NSApp.windows.first ?? ASPresentationAnchor()
        }
    }
}
