import CoreGraphics
import CoreText
import Foundation
import Testing
@testable import EditorEngine

/// Draws realistic screens (dialogs, terminals, .env files, forms) with real fonts, reads them with Vision and checks what Auto-redact
/// finds. Run alone: Vision reading stalls when many suites share one process.
struct PrivacyBenchmarkTests {
    struct Fixture { let name: String; let lines: [String]; let secrets: [String] }

    static let fixtures: [Fixture] = [
        Fixture(name: "key dialog", lines: ["API key created", "Use this key in your application by passing it with the key=API_KEY parameter.", "Your API key",
                                            "AIzaSyDfT3kLm9qp2Rt7Vb4Nc8Wz1Yh5Gf6Ja0E", "Restrict your key to prevent unauthorized use in production."],
                secrets: ["AIzaSyDfT3kLm9qp2Rt7Vb4Nc8Wz1Yh5Gf6Ja0E"]),
        Fixture(name: "env file", lines: ["STRIPE_SECRET_KEY=sk_live_51Nq8x2KJd93LmPz0aT7vB", "DATABASE_URL=postgres://admin:S3cretPass@db.internal:5432/app",
                                          "AWS_ACCESS_KEY_ID=AKIAIOSFODNN7EXAMPLE", "DEBUG=true", "PORT=3000"],
                secrets: ["sk_live_51Nq8x2KJd93LmPz0aT7vB", "postgres://admin:S3cretPass@db.internal:5432/app", "AKIAIOSFODNN7EXAMPLE"]),
        Fixture(name: "terminal", lines: ["maya@MacBook-Pro ~ % ssh deploy@192.168.1.20", "Last login: Tue Dec 16 19:16:32 on ttys001", "export GITHUB_TOKEN=ghp_abcdefghijklmnopqrstuvwxyz0123456789"],
                secrets: ["maya@MacBook-Pro", "192.168.1.20", "ghp_abcdefghijklmnopqrstuvwxyz0123456789"]),
        Fixture(name: "json", lines: ["{", "  \"name\": \"billing-service\",", "  \"password\": \"Tr0ub4dor&3\",", "  \"contact\": \"maya.lindqvist@example.com\",", "  \"retries\": 3", "}"],
                secrets: ["Tr0ub4dor&3", "maya.lindqvist@example.com"]),
        Fixture(name: "login form", lines: ["Sign in to your account", "Username", "jhrahman", "Password", "Tr0ub4dor&3", "Forgot password?"],
                secrets: ["jhrahman", "Tr0ub4dor&3"]),
        Fixture(name: "contact", lines: ["Call us on +46 70 123 45 67 or write to hello@northwind.example", "Pay to IBAN GB82 WEST 1234 5698 7654 32", "Card 4242 4242 4242 4242 exp 08/27"],
                secrets: ["+46 70 123 45 67", "hello@northwind.example", "GB82 WEST 1234 5698 7654 32", "4242 4242 4242 4242"]),
        Fixture(name: "settings", lines: ["Account settings", "Secret key", "k9Fd82LmQz7TnX4vB1cYw", "Version 2.4.1 · Build 1204", "Last synced 2026-12-16"],
                secrets: ["k9Fd82LmQz7TnX4vB1cYw"]),
    ]

    struct Look { let font: String; let size: CGFloat; let dark: Bool }
    static let looks: [Look] = [
        Look(font: "system", size: 14, dark: false), Look(font: "system", size: 18, dark: true), Look(font: "Menlo", size: 12, dark: true),
        Look(font: "Menlo", size: 14, dark: false), Look(font: "Courier", size: 14, dark: false), Look(font: "SFMono-Regular", size: 13, dark: true),
    ]

    /// Draws the lines at 2x (like a Retina screenshot) and returns the picture and where each secret sits, in picture pixels from the top-left.
    static func render(_ fixture: Fixture, _ look: Look) -> (CGImage, [CGRect]) {
        let scale: CGFloat = 2, width = 1100, lineHeight = look.size * 1.9
        let height = Int(lineHeight * CGFloat(fixture.lines.count) + 40)
        let context = CGContext(data: nil, width: width * Int(scale), height: height * Int(scale), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
        context.scaleBy(x: scale, y: scale)
        context.setFillColor(look.dark ? CGColor(red: 0.08, green: 0.09, blue: 0.11, alpha: 1) : CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let font = look.font == "system" ? CTFontCreateUIFontForLanguage(.system, look.size, nil)! : CTFontCreateWithName(look.font as CFString, look.size, nil)
        let ink = look.dark ? CGColor(red: 0.9, green: 0.92, blue: 0.95, alpha: 1) : CGColor(red: 0.1, green: 0.1, blue: 0.12, alpha: 1)
        var rects: [CGRect] = []
        for (index, text) in fixture.lines.enumerated() {
            let attributed = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: ink])
            let line = CTLineCreateWithAttributedString(attributed)
            let baseline = CGFloat(height) - (20 + lineHeight * CGFloat(index) + look.size)
            context.textPosition = CGPoint(x: 24, y: baseline)
            CTLineDraw(line, context)
            for secret in fixture.secrets {
                guard let range = text.range(of: secret) else { continue }
                let ns = NSRange(range, in: text)
                let x0 = CTLineGetOffsetForStringIndex(line, ns.location, nil), x1 = CTLineGetOffsetForStringIndex(line, ns.location + ns.length, nil)
                rects.append(CGRect(x: (24 + x0) * scale, y: (20 + lineHeight * CGFloat(index)) * scale, width: (x1 - x0) * scale, height: look.size * 1.3 * scale))
            }
        }
        return (context.makeImage()!, rects)
    }

    @Test func secretsAreFoundOnRenderedScreens() {
        var expected = 0, hit = 0, stray = 0
        var report: [String] = []
        let started = Date()
        for fixture in Self.fixtures {
            for look in Self.looks {
                let (image, rects) = Self.render(fixture, look)
                let found = PrivacyScanner.scan(image, categories: Set(PrivacyCategory.allCases.filter { $0 != .face && $0 != .name && $0 != .address }))
                var matched = Set<Int>()
                for (index, rect) in rects.enumerated() where found.contains(where: { $0.bounds.intersects(rect) }) { matched.insert(index) }
                let extra = found.filter { finding in !rects.contains { $0.intersects(finding.bounds) } }
                expected += rects.count; hit += matched.count; stray += extra.count
                if matched.count < rects.count || extra.count > 1 {
                    report.append("\(fixture.name) / \(look.font) \(Int(look.size))\(look.dark ? " dark" : ""): missed \(rects.count - matched.count) \(fixture.secrets.enumerated().filter { !matched.contains($0.offset) }.map(\.element)), extra \(extra.map(\.text)), found: \(found.map { "\($0.category):\($0.text)" }), read: \(TextDetector.words(in: image).map(\.text).joined(separator: " ").prefix(400))")
                }
            }
        }
        let cases = Self.fixtures.count * Self.looks.count
        let recall = Double(hit) / Double(max(expected, 1))
        print("PrivacyBenchmark: recall \(hit)/\(expected) (\(Int(recall * 100))%), \(stray) stray findings over \(cases) screens, \(String(format: "%.1f", Date().timeIntervalSince(started) / Double(cases))) s per scan")
        if !report.isEmpty { print("PrivacyBenchmark misses:\n" + report.joined(separator: "\n")) }
        #expect(recall >= 0.95, "recall \(recall): \(report.joined(separator: "\n"))")
        #expect(Double(stray) / Double(cases) <= 0.5, "stray findings \(stray): \(report.joined(separator: "\n"))")
    }
}
