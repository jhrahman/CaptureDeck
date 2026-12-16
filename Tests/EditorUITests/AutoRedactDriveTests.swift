import AppKit
import CoreModels
import EditorEngine
import Testing
@testable import EditorUI

/// Drives the real editor and Auto-redact model on screens like the ones people capture: an API-key dialog, a developer terminal and a
/// sign-in form. Set AUTOREDACT_SHOTS_DIR to also write pictures of the editor, before and after hiding, to look at.
@MainActor
struct AutoRedactDriveTests {
    private static func draw(_ w: Int, _ h: Int, dark: Bool, _ body: (CGContext, (String, CGFloat, CGFloat, CGFloat, Bool, NSColor?) -> Void) -> Void) -> CapturedImage {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        let background = dark ? NSColor(srgbRed: 0.07, green: 0.08, blue: 0.1, alpha: 1) : NSColor.white
        ctx.setFillColor(background.cgColor); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let ink = dark ? NSColor(srgbRed: 0.9, green: 0.92, blue: 0.95, alpha: 1) : NSColor(srgbRed: 0.1, green: 0.1, blue: 0.12, alpha: 1)
        body(ctx) { text, x, y, size, mono, color in
            let font = mono ? NSFont.monospacedSystemFont(ofSize: size, weight: .regular) : NSFont.systemFont(ofSize: size)
            (text as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [.font: font, .foregroundColor: color ?? ink])
        }
        NSGraphicsContext.restoreGraphicsState()
        return CapturedImage(cgImage: ctx.makeImage()!, scale: 1)
    }

    static func keyDialog() -> CapturedImage {
        draw(1080, 560, dark: false) { ctx, text in
            ctx.setFillColor(NSColor(white: 0.55, alpha: 1).cgColor); ctx.fill(CGRect(x: 0, y: 0, width: 1080, height: 560))
            ctx.setFillColor(NSColor.white.cgColor); ctx.fill(CGRect(x: 20, y: 14, width: 870, height: 440))
            text("API key created", 60, 40, 30, false, nil)
            text("Use this key in your application by passing it with the key=API_KEY parameter.", 60, 112, 17, false, nil)
            text("Your API key", 60, 168, 17, false, nil)
            ctx.setStrokeColor(NSColor.lightGray.cgColor); ctx.stroke(CGRect(x: 60, y: 190, width: 780, height: 38))
            text("AIzaSyDfT3kLm9qp2Rt7Vb4Nc8Wz1Yh5Gf6Ja0E", 74, 198, 17, true, nil)
            text("Restrict your key to prevent unauthorized use in production.", 60, 270, 17, false, nil)
            text("CLOSE", 560, 390, 18, false, NSColor.systemBlue); text("RESTRICT KEY", 660, 390, 18, false, NSColor.systemBlue)
        }
    }

    static func terminal() -> CapturedImage {
        draw(1100, 420, dark: true) { _, text in
            let lines = ["maya@MacBook-Pro ~ % cat .env", "STRIPE_SECRET_KEY=sk_live_51Nq8x2KJd93LmPz0aT7vB", "DATABASE_URL=postgres://admin:S3cretPass@db.internal:5432/app",
                         "SUPPORT_EMAIL=help@northwind.example", "PORT=3000", "maya@MacBook-Pro ~ % ssh deploy@192.168.1.20",
                         "Last login: Tue Dec 16 19:16:32 from 10.0.0.7", "deploy@prod-web-01:~$ echo $GITHUB_TOKEN", "ghp_abcdefghijklmnopqrstuvwxyz0123456789"]
            for (i, line) in lines.enumerated() { text(line, 28, 24 + CGFloat(i) * 36, 20, true, nil) }
        }
    }

    static func signIn() -> CapturedImage {
        draw(900, 560, dark: false) { ctx, text in
            ctx.setFillColor(NSColor(white: 0.96, alpha: 1).cgColor); ctx.fill(CGRect(x: 0, y: 0, width: 900, height: 560))
            text("Sign in to your account", 280, 50, 30, false, nil)
            for (i, (label, value)) in [("Username", "jhrahman"), ("Password", "Tr0ub4dor&3"), ("Recovery code", "4821-9937")].enumerated() {
                let y = 130 + CGFloat(i) * 110
                text(label, 280, y, 16, false, NSColor.darkGray)
                ctx.setFillColor(NSColor.white.cgColor); ctx.fill(CGRect(x: 280, y: y + 28, width: 340, height: 44))
                ctx.setStrokeColor(NSColor.lightGray.cgColor); ctx.stroke(CGRect(x: 280, y: y + 28, width: 340, height: 44))
                text(value, 296, y + 40, 18, false, nil)
            }
            text("Forgot password?", 280, 470, 15, false, NSColor.systemBlue)
        }
    }

    private func drive(_ image: CapturedImage, name: String, expect: [PrivacyCategory], forbid: [String] = []) async throws {
        let doc = EditorDocument(original: image, title: name)
        doc.startsWithFullSelection = false
        let vc = EditorViewController(document: doc, settings: nil)
        _ = vc.view
        vc.selectTab(.redact)
        vc.selectTool(id: EditorToolRegistry.autoRedact.id)
        let end = Date().addingTimeInterval(40)
        while vc.inspector.autoRedact.phase != .done, Date() < end { try? await Task.sleep(nanoseconds: 100_000_000) }
        let model = vc.inspector.autoRedact
        #expect(model.phase == .done)
        for category in expect { #expect(model.visible.contains { $0.category == category }, "\(name): no \(category) found in \(model.visible.map(\.text))") }
        for text in forbid { #expect(!model.visible.contains { $0.text.contains(text) }, "\(name): \(text) should not be flagged") }
        let dir = ProcessInfo.processInfo.environment["AUTOREDACT_SHOTS_DIR"]
        if let dir { setenv("UX_PNG_DIR", dir, 1); try UXSnapshotTests.render(vc, width: ToolRibbonView.rowWidth, height: 840, dark: true, name: "\(name)-found") }
        let hidden = model.hideChecked()
        #expect(hidden == model.hidden.count && hidden > 0)
        #expect(doc.annotations.count >= hidden)
        if dir != nil { try UXSnapshotTests.render(vc, width: ToolRibbonView.rowWidth, height: 840, dark: true, name: "\(name)-hidden") }
        // The covers really hide the text: reading the exported picture again finds none of it.
        let exported = doc.exportImage().cgImage
        let reread = TextDetector.words(in: exported).map(\.text).joined(separator: " ")
        for secret in ["AIzaSy", "sk_live", "S3cretPass", "ghp_", "Tr0ub4dor", "4821"] { #expect(!reread.contains(secret), "\(name): \(secret) still readable after hiding: \(reread)") }
        doc.undo()
        #expect(doc.annotations.isEmpty)
    }

    @Test func theReportedKeyDialog() async throws { try await drive(Self.keyDialog(), name: "key-dialog", expect: [.key], forbid: ["API_KEY", "CLOSE"]) }
    @Test func aDeveloperTerminal() async throws { try await drive(Self.terminal(), name: "terminal", expect: [.key, .username, .network, .email]) }
    @Test func aSignInForm() async throws { try await drive(Self.signIn(), name: "sign-in", expect: [.username, .password], forbid: ["Forgot"]) }
}
