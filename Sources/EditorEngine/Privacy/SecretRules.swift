import Foundation

/// A secret with a known shape: a provider's key, a token, a password inside a web address.
struct SecretRule: Sendable {
    /// Shown beside the finding: "Google API key".
    let name: String
    /// Lowercase pieces of which one must be in the line, so most lines never run the pattern.
    let hints: [String]
    let regex: NSRegularExpression

    init(_ name: String, _ hints: [String], _ pattern: String, caseInsensitive: Bool = false) {
        self.name = name
        self.hints = hints
        self.regex = try! NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : [])
    }

    private static let tail = #"(?![A-Za-z0-9_\-])"#       // nothing key-like may follow

    /// The patterns follow the well-known open-source scanners (gitleaks, detect-secrets, trufflehog): a distinctive prefix, then a body of the right length.
    static let all: [SecretRule] = [
        SecretRule("Google API key", ["aiza"], #"\bAIza[0-9A-Za-z_\-]{30,45}"# + tail),
        SecretRule("Google OAuth token", ["ya29."], #"\bya29\.[0-9A-Za-z_\-]{20,}"#),
        SecretRule("Google client secret", ["gocspx"], #"\bGOCSPX-[0-9A-Za-z_\-]{20,}"#),
        SecretRule("Google OAuth client ID", ["googleusercontent"], #"\b\d{8,14}-[a-z0-9]{20,40}\.apps\.googleusercontent\.com"#),
        SecretRule("AWS access key", ["akia", "asia", "abia", "acca", "agpa", "aida", "aroa", "anpa"], #"\b(?:AKIA|ASIA|ABIA|ACCA|AGPA|AIDA|AROA|ANPA)[0-9A-Z]{16}\b"#),
        SecretRule("GitHub token", ["ghp_", "gho_", "ghu_", "ghs_", "ghr_"], #"\bgh[pousr]_[A-Za-z0-9]{20,}"#),
        SecretRule("GitHub token", ["github_pat_"], #"\bgithub_pat_[A-Za-z0-9_]{22,}"#),
        SecretRule("GitLab token", ["glpat-", "glptt-", "glrt-", "gldt-", "glimt-", "glagent-", "gloas-", "glffct-", "glcbt-"],
                   #"\bgl(?:pat|ptt|rt|dt|imt|agent|oas|ffct|cbt)-[A-Za-z0-9_\-]{20,}"#),
        SecretRule("Slack token", ["xox"], #"\bxox[abeposr]-[A-Za-z0-9\-]{10,}"#),
        SecretRule("Slack app token", ["xapp-"], #"\bxapp-\d-[A-Z0-9]+-\d+-[a-z0-9]+"#),
        SecretRule("Slack webhook", ["hooks.slack.com"], #"hooks\.slack\.com/services/T[A-Z0-9]+/B[A-Z0-9]+/[A-Za-z0-9]{16,}"#),
        SecretRule("Stripe secret key", ["sk_", "rk_"], #"\b[sr]k_(?:live|test)_[A-Za-z0-9]{8,}"#),
        SecretRule("Stripe publishable key", ["pk_"], #"\bpk_(?:live|test)_[A-Za-z0-9]{8,}"#),
        SecretRule("Webhook signing secret", ["whsec_"], #"\bwhsec_[A-Za-z0-9]{16,}"#),
        SecretRule("API key", ["_live_", "_test_", "_prod_", "_secret_"], #"\b[a-z]{2,10}_(?:live|test|prod|secret)_[A-Za-z0-9]{12,}"#, caseInsensitive: true),
        SecretRule("OpenAI or Anthropic key", ["sk-"], #"\bsk-(?:ant-|proj-|svcacct-|admin-)?(?=[A-Za-z0-9_\-]*\d)[A-Za-z0-9_\-]{20,}"#),
        SecretRule("Hugging Face token", ["hf_"], #"\bhf_[A-Za-z]{30,}"#),
        SecretRule("npm token", ["npm_"], #"\bnpm_[A-Za-z0-9]{36}"#),
        SecretRule("PyPI token", ["pypi-"], #"\bpypi-AgEIcHlwaS5vcmc[A-Za-z0-9_\-]{50,}"#),
        SecretRule("Twilio key", [], #"\b(?:SK|AC)[0-9a-f]{32}\b"#),
        SecretRule("SendGrid key", ["sg."], #"\bSG\.[A-Za-z0-9_\-]{16,}\.[A-Za-z0-9_\-]{16,}"#),
        SecretRule("Mailgun key", ["key-"], #"\bkey-[0-9a-f]{32}\b"#),
        SecretRule("Mailchimp key", ["-us"], #"\b[0-9a-f]{32}-us\d{1,2}\b"#),
        SecretRule("Shopify token", ["shp"], #"\bshp(?:at|ss|ca|pa)_[a-f0-9]{32}"#),
        SecretRule("DigitalOcean token", ["_v1_"], #"\bdo[por]_v1_[a-f0-9]{64}"#),
        SecretRule("Discord bot token", ["."], #"\b[MNO][A-Za-z0-9_\-]{23,25}\.[A-Za-z0-9_\-]{6}\.[A-Za-z0-9_\-]{27,38}"#),
        SecretRule("Discord webhook", ["webhooks"], #"discord(?:app)?\.com/api/webhooks/\d+/[A-Za-z0-9_\-]{20,}"#),
        SecretRule("Telegram bot token", [":aa"], #"\b\d{8,10}:AA[A-Za-z0-9_\-]{33}\b"#),
        SecretRule("Azure key", ["accountkey", "sharedaccesskey"], #"(?:AccountKey|SharedAccessKey)=[A-Za-z0-9+/=]{20,}"#, caseInsensitive: true),
        SecretRule("Square token", ["sq0"], #"\bsq0(?:atp|csp)-[A-Za-z0-9_\-]{22,}"#),
        SecretRule("Atlassian token", ["atatt3"], #"\bATATT3[A-Za-z0-9_\-=]{50,}"#),
        SecretRule("Linear key", ["lin_api_"], #"\blin_api_[A-Za-z0-9]{30,}"#),
        SecretRule("Notion token", ["secret_", "ntn_"], #"\b(?:secret_|ntn_)[A-Za-z0-9]{40,}"#),
        SecretRule("Postman key", ["pmak-"], #"\bPMAK-[0-9a-f]{24}-[0-9a-f]{34}"#),
        SecretRule("Figma token", ["figd_"], #"\bfigd_[A-Za-z0-9_\-]{30,}"#),
        SecretRule("Sentry token", ["sntrys_"], #"\bsntrys_[A-Za-z0-9+/=_\-]{40,}"#),
        SecretRule("Grafana token", ["glsa_"], #"\bglsa_[A-Za-z0-9]{32}_[a-f0-9]{8}"#),
        SecretRule("Databricks token", ["dapi"], #"\bdapi[a-f0-9]{32}\b"#),
        SecretRule("Docker token", ["dckr_pat_"], #"\bdckr_pat_[A-Za-z0-9_\-]{20,}"#),
        SecretRule("Doppler token", ["dp.pt."], #"\bdp\.pt\.[A-Za-z0-9]{40,}"#),
        SecretRule("Supabase token", ["sbp_"], #"\bsbp_[a-f0-9]{40}"#),
        SecretRule("Replicate token", ["r8_"], #"\br8_[A-Za-z0-9]{30,}"#),
        SecretRule("Pinecone key", ["pcsk_"], #"\bpcsk_[A-Za-z0-9_]{40,}"#),
        SecretRule("Groq key", ["gsk_"], #"\bgsk_[A-Za-z0-9]{40,}"#),
        SecretRule("Perplexity key", ["pplx-"], #"\bpplx-[A-Za-z0-9]{40,}"#),
        SecretRule("xAI key", ["xai-"], #"\bxai-[A-Za-z0-9]{60,}"#),
        SecretRule("Mapbox token", ["eyj"], #"\b[sp]k\.eyJ[A-Za-z0-9_\-]{20,}\.[A-Za-z0-9_\-]{10,}"#),
        SecretRule("JSON web token", ["eyj"], #"\beyJ[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{8,}"#),
        SecretRule("Password in a web address", ["://"], #"\b[A-Za-z][A-Za-z0-9+.\-]{1,15}://[^\s:/@]{1,64}:[^\s@/]{3,128}@[^\s]+"#),
        SecretRule("Key in a web address", ["token=", "key=", "secret=", "password=", "passwd=", "sig=", "signature=", "x-amz", "x-goog"],
                   #"[?&](?:access[_\-]?token|auth[_\-]?token|api[_\-]?key|apikey|token|secret|password|passwd|sig|signature|x-amz-signature|x-amz-security-token|x-amz-credential|x-goog-signature)=[A-Za-z0-9%_\-.~+/=]{8,}"#,
                   caseInsensitive: true),
        SecretRule("Authorization header", ["authorization"], #"Authorization\s*:?\s*(?:Bearer|Basic|Token|Digest)\s+[A-Za-z0-9_\-.=+/~]{12,}"#, caseInsensitive: true),
        SecretRule("Bearer token", ["bearer"], #"\bBearer\s+[A-Za-z0-9_\-.=+/~]{20,}"#),
    ]
}
