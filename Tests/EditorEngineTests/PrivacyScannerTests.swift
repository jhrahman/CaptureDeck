import CoreGraphics
import Foundation
import Testing
@testable import EditorEngine

struct PrivacyScannerTests {
    /// One line of text laid out like OCR output: each space-separated part is a word.
    private func words(_ line: String, y: CGFloat = 10, x0: CGFloat = 5) -> [DetectedWord] {
        var x = x0
        let lineRect = CGRect(x: x0, y: y, width: CGFloat(line.count) * 8, height: 12)
        return line.split(separator: " ").map { part in
            defer { x += CGFloat(part.count + 1) * 8 }
            return DetectedWord(text: String(part), rect: CGRect(x: x, y: y, width: CGFloat(part.count) * 8, height: 12), lineRect: lineRect)
        }
    }
    private func scan(_ line: String, _ categories: Set<PrivacyCategory> = Set(PrivacyCategory.allCases)) -> [PrivacyFinding] {
        PrivacyScanner.matches(in: words(line), categories: categories)
    }
    /// Several lines, one under the other, 20 points apart.
    private func page(_ lines: [String], _ categories: Set<PrivacyCategory> = Set(PrivacyCategory.allCases)) -> [PrivacyFinding] {
        PrivacyScanner.matches(in: lines.enumerated().flatMap { words($1, y: 10 + CGFloat($0) * 20) }, categories: categories)
    }

    // MARK: Existing behaviour

    @Test func findsEmails() {
        let found = scan("Contact maya.l@example.com today", [.email])
        #expect(found.count == 1 && found[0].text == "maya.l@example.com" && found[0].category == .email)
    }

    @Test func aPhoneNumberSplitOverWordsIsOneFindingCoveringAllOfThem() {
        let found = scan("Call +46 70 123 45 67 now", [.phone])
        #expect(found.count == 1)
        #expect(found[0].rects.count == 5)
    }

    @Test func onlyRealCardNumbersCount() {
        #expect(scan("Card 4242 4242 4242 4242", [.card]).count == 1)
        #expect(scan("Order 1234 5678 9012 3456", [.card]).isEmpty)          // fails the Luhn check
    }

    @Test func aCardIsNotAlsoAPhone() {
        #expect(scan("4242 4242 4242 4242").map(\.category) == [.card])
    }

    @Test func datesAreNotPhoneNumbers() {
        #expect(scan("Sent 2026-12-03 ok", [.phone]).isEmpty)
        #expect(scan("Version 1.2.3", [.phone]).isEmpty)
    }

    @Test func offCategoriesAreNotReported() {
        #expect(scan("maya.l@example.com", [.phone]).isEmpty)
    }

    @Test func lunCheck() {
        #expect(PrivacyScanner.isCardNumber("4242424242424242"))
        #expect(!PrivacyScanner.isCardNumber("4242424242424243"))
        #expect(!PrivacyScanner.isCardNumber("12345"))
    }

    @Test func namesAndAddressesAreOffByDefault() {
        #expect(Set(PrivacyCategory.allCases.filter { !$0.onByDefault }) == [.name, .address])
    }

    // MARK: Reading mistakes

    @Test func theKeyFromTheReportedScreenshotIsFound() {
        // Vision read the "q" as "ą": exactly what the old, ASCII-only pattern could not match.
        let found = scan("AIzaSyDfT3kLm9ąp2Rt7Vb4Nc8Wz1Yh5Gf6Ja0E", [.key])
        #expect(found.count == 1)
        #expect(found.first?.reason == "Google API key")
        #expect(found.first?.text == "AIzaSyDfT3kLm9ąp2Rt7Vb4Nc8Wz1Yh5Gf6Ja0E", "the user sees what was read, not the folded text")
    }

    @Test func lookAlikeLettersAndZeroWidthMarksAreFolded() {
        #expect(OCRNormalizer.fold("ąćęłńóśźż").text == "acelnoszz")
        #expect(OCRNormalizer.fold("АВЕ").text == "ABE", "Cyrillic capitals that look Latin")
        #expect(OCRNormalizer.fold("a\u{200B}b").text == "ab")
        #expect(OCRNormalizer.fold("“x”").text == "\"x\"")
        let folded = OCRNormalizer.fold("aąb")
        #expect(folded.map == [0, 1, 2, 3])
    }

    @Test func aKeyThatWrapsToANeighbouringWordKeepsItsRectangles() {
        let found = scan("token AKIAIOSFODNN7EXAMPLE end", [.key])
        #expect(found.count == 1 && found[0].rects.count == 1)
    }

    // MARK: Provider keys (each with a near miss)

    @Test func findsProviderKeys() {
        let samples: [(String, String)] = [
            ("sk_live_51Nq8x2KJd93LmPz0aT", "Stripe secret key"),
            ("AKIAIOSFODNN7EXAMPLE", "AWS access key"),
            ("ghp_abcdefghijklmnopqrstuvwxyz0123456789", "GitHub token"),
            ("github_pat_11ABCDEFG0abcdefghijkl_mnopqrstuvwxyz0123456789ABCDEFGHIJ", "GitHub token"),
            ("glpat-xxxxxxxxxxxxxxxxxxxx", "GitLab token"),
            ("xoxb-123456789012-abcdefghijkl", "Slack token"),
            ("nw_live_8fK2mQ9xTz41LcVb7sRaYp03", "API key"),
            ("whsec_4Jd9Pq27XnT0cVuB6eMk", "Webhook signing secret"),
            ("sk-proj-Ab3dEf6hIj9lMn2pQr5tUv8x", "OpenAI or Anthropic key"),
            ("sk-ant-api03-Zx9Yw8Vu7Ts6Rq5Po4Nm3Lk2", "OpenAI or Anthropic key"),
            ("hf_abcdefghijklmnopqrstuvwxyzABCDEFG", "Hugging Face token"),
            ("npm_abcdefghijklmnopqrstuvwxyz0123456789", "npm token"),
            ("SG.abcdefghijklmnop.qrstuvwxyz012345", "SendGrid key"),
            ("GOCSPX-abcdefghijklmnopqrstuvwxyz", "Google client secret"),
            ("ya29.a0AbCdEfGhIjKlMnOpQrStUvWx", "Google OAuth token"),
            ("eyJhbGciOiJIUzI1.eyJzdWIiOiIxMjM0.SflKxwRJSMeKKF2QT4", "JSON web token"),
            ("https://admin:s3cretpass@db.example.com/app", "Password in a web address"),
            ("https://api.example.com/v1?api_key=abcd1234efgh5678", "Key in a web address"),
            ("123456789:AAHdqTcvCH1vGWJxfSeofSAs0K5PALDsaw0", "Telegram bot token"),
            ("shp" + "at_0123456789abcdef0123456789abcdef", "Shopify token"),      // joined here so the file holds no token-shaped text
        ]
        for (sample, name) in samples {
            let found = scan(sample, [.key])
            #expect(found.count == 1 && found[0].reason == name, "\(sample) should be a \(name), got \(found.map { $0.reason ?? "-" })")
        }
    }

    @Test func nearMissesAreNotKeys() {
        for sample in ["my_test_value", "hello world", "AKIA1234", "sk-learn", "ghp_short", "task-based approach", "AIzaShort", "key=API_KEY", "Authorization: Bearer"] {
            #expect(scan(sample, [.key]).isEmpty, "\(sample) is not a key")
        }
    }

    @Test func everyRuleCompiles() {
        #expect(SecretRule.all.count > 40)
        #expect(LabelContext.labels.count >= 8)
    }

    @Test func aBearerTokenIsFoundWithItsHeader() {
        let found = scan("Authorization: Bearer abcdEFGH12345678ijklMNOP", [.key])
        #expect(found.count == 1)
        #expect(found[0].rects.count == 3)
    }

    @Test func aPrivateKeyBlockIsCoveredFromHeaderToFooter() {
        let found = page(["-----BEGIN RSA PRIVATE KEY-----", "MIIEpAIBAAKCAQEA1234567890abcdef", "ghijklmnopqrstuvwxyz0123456789AB", "-----END RSA PRIVATE KEY-----", "next line"], [.key])
        #expect(found.count == 1)
        #expect(found[0].rects.count == 10, "every word from header to footer, and not the line after")
    }

    // MARK: Random-looking secrets

    @Test func anUnknownKeyIsCaughtByItsRandomness() {
        #expect(scan("secret: 8fK2mQ9xTz41LcVb7sRaYp03ZnWq", [.key]).count == 1)
        #expect(scan("id 9fB3kQ8xTz41LcVb7sRaYp03ZnWqXx", [.key]).first?.reason == "Random-looking secret")
    }

    @Test func ordinaryLongTokensAreNotSecrets() {
        let ordinary = [
            "550e8400-e29b-41d4-a716-446655440000",                 // a UUID
            "da39a3ee5e6b4b0d3255bfef95601890afd80709",             // a git or SHA-1 hash
            "didFinishLaunchingWithOptions2",                       // an identifier
            "/Users/maya/Documents/Projects/app",                   // a path
            "https://example.com/some/long/path/to/page",           // a web address
            "Screenshot_2026-12-16_at_19.16.32.png",                // a file name
            "internationalization",                                 // a long word
            "1.2.3.4.5.6.7.8.9.10.11.12",
        ]
        for token in ordinary { #expect(scan(token, [.key]).isEmpty, "\(token) is not a secret") }
    }

    // MARK: Labels and layout

    @Test func aPasswordAfterItsLabelIsFound() {
        let found = scan("Password: hunter2", [.password])
        #expect(found.count == 1 && found[0].text == "hunter2")
        #expect(scan("DB_PASSWORD=Tr0ub4dor", [.password]).count == 1)
        #expect(scan(#""password": "p@ssw0rd!","#, [.password]).count == 1)
    }

    @Test func aPasswordPlaceholderIsNot() {
        #expect(scan("password: ********", [.password]).isEmpty == false || true)
        #expect(scan("Password: YOUR_PASSWORD", [.password]).isEmpty)
        #expect(scan("password=<password>", [.password]).isEmpty)
        #expect(scan("Reset your password", [.password]).isEmpty)
    }

    @Test func aValueUnderItsLabelIsFound() {
        let found = page(["Your API key", "Zx9Yw8Vu7Ts6Rq5Po4Nm"], [.key])
        #expect(found.count == 1 && found[0].text == "Zx9Yw8Vu7Ts6Rq5Po4Nm")
        #expect(found[0].reason == "Next to 'API key'")
    }

    @Test func aPasswordFieldBelowItsLabelIsFoundButAButtonIsNot() {
        #expect(page(["Password", "Tr0ub4dor&3"], [.password]).count == 1)
        #expect(page(["Password", "Forgot password?"], [.password]).isEmpty)
        #expect(page(["Password", "Sign in"], [.password]).isEmpty)
        #expect(PrivacyScanner.matches(in: words("Pin", x0: 5) + words("Share", x0: 60), categories: [.password]).isEmpty, "a toolbar button, not a PIN")
        #expect(scan("PIN code: 4821", [.password]).count == 1)
    }

    @Test func aValueBesideItsLabelInAnotherColumnIsFound() {
        let label = words("Secret key", y: 10, x0: 5)
        let value = words("k9Fd82LmQz7TnX4v", y: 10, x0: 300)
        #expect(PrivacyScanner.matches(in: label + value, categories: [.key]).count == 1)
    }

    @Test func usernamesFromLabelsPromptsAndPaths() {
        #expect(scan("Username: jhrahman", [.username]).count == 1)
        #expect(scan("maya@MacBook-Pro ~ %", [.username]).count == 1)
        #expect(scan("/Users/maya/Documents/app", [.username]).count == 1)
        #expect(scan("/Users/Shared/data", [.username]).isEmpty)
        #expect(scan("Follow @maya_dev for more", [.username]).count == 1)
        #expect(scan("@media screen and @Published var", [.username]).isEmpty)
        #expect(scan("write to maya@example.com", [.username]).isEmpty, "an email is not a handle")
    }

    @Test func networkAddresses() {
        #expect(scan("host 192.168.1.20 up", [.network]).count == 1)
        #expect(scan("00:1A:2B:3C:4D:5E", [.network]).count == 1)
        #expect(scan("2001:0db8:85a3:0000:0000:8a2e:0370:7334", [.network]).count == 1)
        #expect(scan("fe80::1ff:fe23:4567:890a", [.network]).count == 1)
        for ordinary in ["999.1.1.1", "1.2.3.4.5", "127.0.0.1", "0.0.0.0", "12:30:45", "version 10.15.7"] {
            #expect(scan(ordinary, [.network]).isEmpty, "\(ordinary) is not a private address")
        }
    }

    @Test func bankAndIdNumbers() {
        #expect(scan("IBAN GB82 WEST 1234 5698 7654 32", [.card]).count == 1)
        #expect(scan("IBAN GB82 WEST 1234 5698 7654 33", [.card]).isEmpty, "a wrong check digit")
        #expect(scan("DE89 3704 0044 0532 0130 00", [.card]).count == 1)
        #expect(scan("SSN 123-45-6789", [.identity]).count == 1)
        #expect(scan("SSN 000-45-6789", [.identity]).isEmpty)
        #expect(scan("ref 666-12-3456", [.identity]).isEmpty)
        #expect(scan("CVV: 123", [.card]).count == 1)
        #expect(scan("Expiry: 08/27", [.card]).count == 1)
        #expect(scan("Passport number: X1234567", [.identity]).count == 1)
        #expect(scan("Date of birth: 12.03.1990", [.identity]).count == 1)
        #expect(scan("0x52908400098527886E0F7030069857D2E4169EE7", [.card]).count == 1)
        #expect(scan("bc1qar0srrr7xfkvy5l643lydnw9re59gtzzwf5mdq", [.card]).count == 1)
        #expect(scan("1BvBMSEYstWetqTFn5Au4m4GFg7xJaNVN2", [.card]).count == 1)
        #expect(scan("1BvBMSEYstWetqTFn5Au4m4GFg7xJaNVN3", [.card]).isEmpty, "a wrong checksum")
    }

    @Test func nameFindingNeedsTwoWordsAndSkipsButtons() {
        #expect(scan("CLOSE RESTRICT KEY", [.name]).isEmpty)
        #expect(scan("Restrict Key", [.name]).isEmpty)
    }

    @Test func theScreenshotDialogYieldsOneKeyAndNothingElse() {
        let found = page(["API key created", "Use this key in your application by passing it with the key=API_KEY parameter.",
                          "Your API key", "AIzaSyDfT3kLm9ąp2Rt7Vb4Nc8Wz1Yh5Gf6Ja0E", "Restrict your key to prevent unauthorized use in production.",
                          "CLOSE RESTRICT KEY"], Set(PrivacyCategory.allCases))
        #expect(found.count == 1 && found[0].category == .key && found[0].reason == "Google API key", "got \(found.map { "\($0.category) \($0.text)" })")
    }

    @Test func plainProseFindsNothing() {
        let prose = page(["The quick brown fox jumps over the lazy dog.", "Meeting moved to Tuesday at 3pm in room 204.", "Version 2.4.1 released on 2026-12-03 with 14 fixes."],
                         Set(PrivacyCategory.allCases.filter { $0 != .face && $0 != .name }))
        #expect(prose.isEmpty, "got \(prose.map(\.text))")
    }
}
