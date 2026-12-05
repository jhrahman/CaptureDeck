import Foundation

/// Sends one request and returns the answer. The real one uses the network; tests use a fake.
public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionTransport: HTTPTransport {
    public init() {}
    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw OnlineTranslationError.badAnswer }
        return (data, http)
    }
}

/// Why an online translation did not work, in plain words.
public enum OnlineTranslationError: LocalizedError, Equatable {
    case offline
    case dailyLimitReached
    case rateLimited
    case badAnswer
    case server(Int)
    case message(String)

    public var errorDescription: String? {
        switch self {
        case .offline: "There is no internet connection. Online translation needs one."
        case .dailyLimitReached: "The free online translator has reached its daily limit (about 5,000 characters). Try again tomorrow, or use Apple's translator on this Mac in Settings → Editor → Translation."
        case .rateLimited: "The online translator is busy. Wait a moment and try again."
        case .badAnswer: "The online translator sent an answer that could not be read."
        case .server(let code): "The online translator is not available right now (error \(code))."
        case .message(let text): text
        }
    }
}

/// Free online translation by MyMemory (translated.net): no account and no key. The text being translated is sent to them, and nothing else.
/// The free allowance is about 5,000 characters a day, and one request holds at most 500 characters, so long texts are cut at
/// sentence ends and put back together.
public struct MyMemoryTranslator: Sendable {
    public static let endpoint = URL(string: "https://api.mymemory.translated.net/get")!
    /// Kept well under the 500 limit (which is counted in bytes, and a Japanese letter is three of them).
    static let maxBytesPerRequest = 440
    static let parallelRequests = 4

    private let transport: any HTTPTransport

    public init(transport: any HTTPTransport = URLSessionTransport()) { self.transport = transport }

    /// One translation for each text, in the same order. `source` nil lets the service work it out.
    public func translate(_ texts: [String], from source: String?, to target: String) async throws -> [String] {
        var plan: [[Chunk]] = []
        var seen: [String: Int] = [:]                               // the same line twice is asked once
        var unique: [String] = []
        for text in texts {
            let chunks = Self.chunks(of: text)
            plan.append(chunks)
            for chunk in chunks where chunk.text.contains(where: { $0.isLetter || $0.isNumber }) {
                if seen[chunk.text] == nil { seen[chunk.text] = unique.count; unique.append(chunk.text) }
            }
        }
        var answers = [String?](repeating: nil, count: unique.count)
        try await withThrowingTaskGroup(of: (Int, String).self) { group in
            var next = 0
            func launch() {
                guard next < unique.count else { return }
                let index = next, string = unique[index]
                next += 1
                group.addTask { (index, try await self.translateOne(string, from: source, to: target)) }
            }
            for _ in 0..<min(Self.parallelRequests, unique.count) { launch() }
            while let (index, answer) = try await group.next() { answers[index] = answer; launch() }
        }
        return plan.map { chunks in
            var result = ""
            for chunk in chunks {
                var piece = chunk.text
                if let index = seen[chunk.text], let answer = answers[index] { piece = answer }
                result += piece + chunk.separator
            }
            return result
        }
    }

    // MARK: One request

    func translateOne(_ string: String, from source: String?, to target: String) async throws -> String {
        var parts = URLComponents(url: Self.endpoint, resolvingAgainstBaseURL: false)!
        parts.queryItems = [URLQueryItem(name: "q", value: string),
                            URLQueryItem(name: "langpair", value: Self.langpair(from: source, to: target))]
        var request = URLRequest(url: parts.url!)
        request.timeoutInterval = 20
        do {
            let (data, response) = try await transport.send(request)
            switch response.statusCode {
            case 200: return try Self.parse(data)
            case 429: throw OnlineTranslationError.rateLimited
            default:
                // MyMemory answers a used-up allowance with 429 or with a JSON body; read it either way.
                if let known = try? Self.parse(data) { return known }
                throw OnlineTranslationError.server(response.statusCode)
            }
        } catch let error as OnlineTranslationError {
            throw error
        } catch let error as URLError where [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .cannotFindHost, .cannotConnectToHost, .timedOut].contains(error.code) {
            throw OnlineTranslationError.offline
        }
    }

    /// MyMemory's own names for languages: "ja|en", and "Autodetect" when the source is not known.
    static func langpair(from source: String?, to target: String) -> String {
        func code(_ identifier: String) -> String {
            switch identifier {
            case "zh-Hans", "zh": "zh-CN"
            case "zh-Hant": "zh-TW"
            case "nb": "no"
            default: identifier
            }
        }
        return "\(source.map(code) ?? "Autodetect")|\(code(target))"
    }

    // MARK: The answer

    static func parse(_ data: Data) throws -> String {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw OnlineTranslationError.badAnswer }
        if (json["quotaFinished"] as? Bool) == true { throw OnlineTranslationError.dailyLimitReached }
        let status = (json["responseStatus"] as? Int) ?? Int((json["responseStatus"] as? String) ?? "") ?? 200
        let text = ((json["responseData"] as? [String: Any])?["translatedText"] as? String) ?? ""
        if text.uppercased().hasPrefix("MYMEMORY WARNING") { throw OnlineTranslationError.dailyLimitReached }
        if status == 429 { throw OnlineTranslationError.dailyLimitReached }
        if status != 200 {
            let detail = (json["responseDetails"] as? String) ?? ""
            throw OnlineTranslationError.message(detail.isEmpty ? "The online translator refused this request (\(status))." : detail.capitalized)
        }
        guard !text.isEmpty else { throw OnlineTranslationError.badAnswer }
        return decodeEntities(text)
    }

    /// The service sends HTML entities for quotes and ampersands ("It&#39;s").
    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var result = text
        for (entity, plain) in [("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " ")] {
            result = result.replacingOccurrences(of: entity, with: plain)
        }
        // Numbers: &#8217; and &#x2019;
        let pattern = try? NSRegularExpression(pattern: "&#(x?)([0-9A-Fa-f]+);")
        let ns = result as NSString
        var out = "", last = 0
        for match in pattern?.matches(in: result, range: NSRange(location: 0, length: ns.length)) ?? [] {
            out += ns.substring(with: NSRange(location: last, length: match.range.location - last))
            let hex = ns.substring(with: match.range(at: 1)) == "x"
            let digits = ns.substring(with: match.range(at: 2))
            if let value = UInt32(digits, radix: hex ? 16 : 10), let scalar = Unicode.Scalar(value) { out += String(Character(scalar)) }
            else { out += ns.substring(with: match.range) }
            last = match.range.location + match.range.length
        }
        out += ns.substring(from: last)
        return out.replacingOccurrences(of: "&amp;", with: "&")                      // last, so "&amp;lt;" stays "&lt;"
    }

    // MARK: Cutting long text

    struct Chunk: Equatable {
        var text: String
        /// What followed it in the original (a line break, or a space), so the pieces go back together as they were.
        var separator: String
    }

    /// Pieces of at most `maxBytes` UTF-8 bytes, cut at line breaks first, then sentence ends, then spaces, and only then in the middle of a word.
    static func chunks(of text: String, maxBytes: Int = maxBytesPerRequest) -> [Chunk] {
        var result: [Chunk] = []
        let lines = text.components(separatedBy: "\n")
        for (index, line) in lines.enumerated() {
            let lineEnd = index < lines.count - 1 ? "\n" : ""
            var pieces = splitLine(line, maxBytes: maxBytes)
            if pieces.isEmpty { pieces = [Chunk(text: "", separator: "")] }
            pieces[pieces.count - 1].separator += lineEnd
            result += pieces
        }
        return result
    }

    private static func splitLine(_ line: String, maxBytes: Int) -> [Chunk] {
        guard line.utf8.count > maxBytes else { return line.isEmpty ? [] : [Chunk(text: line, separator: "")] }
        var result: [Chunk] = []
        var rest = Substring(line)
        while rest.utf8.count > maxBytes {
            var end = rest.startIndex, lastBreak: String.Index?, lastSpace: String.Index?
            var bytes = 0
            for index in rest.indices {
                let character = rest[index]
                bytes += String(character).utf8.count
                if bytes > maxBytes { break }
                end = rest.index(after: index)
                if "。.!?！？".contains(character) { lastBreak = end }
                if character == " " { lastSpace = end }
            }
            let cut = lastBreak ?? lastSpace ?? end
            let piece = rest[rest.startIndex..<cut]
            var separator = ""
            if lastBreak == nil, lastSpace != nil, piece.hasSuffix(" ") { separator = " " }
            result.append(Chunk(text: separator.isEmpty ? String(piece) : String(piece.dropLast()), separator: separator))
            rest = rest[cut...]
            if rest.first == " " && lastBreak != nil { result[result.count - 1].separator = " "; rest = rest.dropFirst() }
        }
        if !rest.isEmpty { result.append(Chunk(text: String(rest), separator: "")) }
        return result
    }
}
