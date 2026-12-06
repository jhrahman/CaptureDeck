import Cloud
import Settings
import SwiftUI

/// The part of Cloud Upload settings that holds secrets: S3 keys, and Google sign-in. Nothing here is stored in settings files.
struct CloudCredentialsView: View {
    let store: SettingsStore
    @State private var access = ""
    @State private var secret = ""
    @State private var hasKeys = CloudCredentials.s3Keys().access.isEmpty == false
    @State private var testing = false
    @State private var message: (text: String, failed: Bool)?
    @State private var signedInAs: String? = DriveSession.shared.isSignedIn ? (DriveSession.shared.email ?? "Signed in") : nil
    @State private var signingIn = false

    private var driveSettings: CloudSettings { CloudSettings.make(string: { store.string($0) }, bool: { store.bool($0) }, double: { store.double($0) }) }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                Text("S3-compatible storage").font(.headline)
                if hasKeys {
                    Label("Access key and secret key are saved in your Keychain.", systemImage: "key.fill").font(.callout).foregroundStyle(.secondary)
                    HStack {
                        Button(testing ? "Testing…" : "Test connection") { testS3() }.disabled(testing)
                        Button("Remove keys", role: .destructive) { CloudCredentials.forgetS3(); hasKeys = false; message = nil }
                    }
                } else {
                    TextField("Access key ID", text: $access).textFieldStyle(.roundedBorder)
                    SecureField("Secret access key", text: $secret).textFieldStyle(.roundedBorder)
                    Button("Save keys") {
                        CloudCredentials.saveS3(access: access.trimmingCharacters(in: .whitespacesAndNewlines), secret: secret.trimmingCharacters(in: .whitespacesAndNewlines))
                        access = ""; secret = ""; hasKeys = true
                    }.disabled(access.trimmingCharacters(in: .whitespaces).isEmpty || secret.isEmpty)
                }
                Text("Test connection uses the endpoint, region and bucket you last applied.").font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Text("Google Drive").font(.headline)
                if let who = signedInAs {
                    Label("Connected as \(who)", systemImage: "person.crop.circle.badge.checkmark").font(.callout)
                    Button("Disconnect") { Task { await DriveSession.shared.signOut(); signedInAs = nil; message = nil } }
                } else {
                    Button(signingIn ? "Waiting for Google…" : "Connect Google Drive") { signIn() }.disabled(signingIn || !GoogleAuth.isAvailable)
                    if !GoogleAuth.isAvailable {
                        Text("Google Drive is not available in this build.").font(.caption).foregroundStyle(.secondary)
                    }
                    Text("CaptureDeck only sees files it creates itself (the drive.file permission).").font(.caption).foregroundStyle(.secondary)
                }
            }
            if let message {
                Text(message.text).font(.callout).foregroundStyle(message.failed ? Color.red : Color.green).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func testS3() {
        testing = true
        message = nil
        let config = driveSettings.withSavedSecrets().s3
        Task {
            do {
                try await S3Provider(config: config).testConnection()
                message = ("Connected. A test file was written and removed.", false)
            } catch let error as CloudError { message = (error.message, true) } catch { message = ("The test failed.", true) }
            testing = false
        }
    }

    private func signIn() {
        signingIn = true
        message = nil
        let override = store.string(CloudSettingKey.driveClientID)
        Task {
            do {
                try await GoogleSignIn.run(clientIDOverride: override)
                signedInAs = DriveSession.shared.email ?? "Signed in"
            } catch CloudError.cancelled {
            } catch let error as CloudError { message = (error.message, true) } catch { message = ("Sign-in failed.", true) }
            signingIn = false
        }
    }
}
