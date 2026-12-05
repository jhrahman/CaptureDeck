import Foundation
import Testing
@testable import EditorEngine

/// Answers like MyMemory does, and records what was asked.
final class FakeTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var requests: [URLRequest] = []
    var handler: @Sendable (URLRequest) throws -> (Int, String) = { request in
        let q = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!.first { $0.name == "q" }!.value!
        return (200, FakeTransport.json("T(" + q + ")"))
    }

    static func json(_ text: String, status: Int = 200, quotaFinished: Bool = false) -> String {
        let escaped = String(data: try! JSONSerialization.data(withJSONObject: [text], options: []), encoding: .utf8)!.dropFirst().dropLast()
        return "{\"responseData\":{\"translatedText\":\(escaped),\"match\":1},\"quotaFinished\":\(quotaFinished),\"responseStatus\":\(status),\"responseDetails\":\"\"}"
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        record(request)
        let (code, body) = try handler(request)
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!)
    }

    private func record(_ request: URLRequest) { lock.withLock { requests.append(request) } }

    func query(_ name: String, at index: Int = 0) -> String? {
        URLComponents(url: requests[index].url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value
    }
}

@Suite struct MyMemoryTests {
    @Test func translatesInOrderAndAsksForTheRightLanguages() async throws {
        let transport = FakeTransport()
        let result = try await MyMemoryTranslator(transport: transport).translate(["Hello", "World"], from: "en", to: "fr")
        #expect(result == ["T(Hello)", "T(World)"])
        #expect(Set((0..<2).map { transport.query("langpair", at: $0) }) == ["en|fr"])
        #expect(transport.requests[0].url?.host == "api.mymemory.translated.net")
    }

    @Test func anUnknownSourceIsAutodetected() async throws {
        let transport = FakeTransport()
        _ = try await MyMemoryTranslator(transport: transport).translate(["Hola"], from: nil, to: "en")
        #expect(transport.query("langpair") == "Autodetect|en")
    }

    @Test func languageCodesAreMappedToTheServicesNames() {
        #expect(MyMemoryTranslator.langpair(from: "zh-Hans", to: "en") == "zh-CN|en")
        #expect(MyMemoryTranslator.langpair(from: "ja", to: "zh-Hant") == "ja|zh-TW")
        #expect(MyMemoryTranslator.langpair(from: "nb", to: "de") == "no|de")
        #expect(MyMemoryTranslator.langpair(from: nil, to: "fr") == "Autodetect|fr")
    }

    @Test func theTextIsSentAsAQueryValueSoSymbolsSurvive() async throws {
        let transport = FakeTransport()
        let tricky = "Tom & Jerry = 100%? ñ 日本語 #1"
        _ = try await MyMemoryTranslator(transport: transport).translate([tricky], from: "en", to: "fr")
        #expect(transport.query("q") == tricky)
    }

    @Test func linesWithoutLettersOrNumbersAreNotSentButKept() async throws {
        let transport = FakeTransport()
        let result = try await MyMemoryTranslator(transport: transport).translate(["---", "Hello"], from: "en", to: "fr")
        #expect(result == ["---", "T(Hello)"])
        #expect(transport.requests.count == 1)
    }

    @Test func theSameLineIsOnlyAskedOnce() async throws {
        let transport = FakeTransport()
        let result = try await MyMemoryTranslator(transport: transport).translate(["Save", "Cancel", "Save", "Save"], from: "en", to: "fr")
        #expect(result == ["T(Save)", "T(Cancel)", "T(Save)", "T(Save)"])
        #expect(transport.requests.count == 2)
    }

    @Test func longTextIsCutAtSentenceEndsUnderTheLimitAndPutBack() async throws {
        let sentences = (1...30).map { "Sentence number \($0) is an ordinary one with some words." }
        let text = sentences.joined(separator: " ")
        let transport = FakeTransport()
        let result = try await MyMemoryTranslator(transport: transport).translate([text], from: "en", to: "fr")
        #expect(transport.requests.count >= 4 && transport.requests.count < 30, "grouped, not one request per sentence")
        for i in 0..<transport.requests.count { #expect((transport.query("q", at: i) ?? "").utf8.count <= 440, "request \(i)") }
        // Whole sentences are never split, and the pieces come back in order with single spaces between them.
        let unwrapped = result[0].replacingOccurrences(of: "T(", with: "").replacingOccurrences(of: ")", with: "")
        #expect(unwrapped == text)
    }

    @Test func japaneseCountsThreeBytesAPieceAndStillFits() async throws {
        let text = String(repeating: "エラーが発生しました。", count: 60)
        let transport = FakeTransport()
        let result = try await MyMemoryTranslator(transport: transport).translate([text], from: "ja", to: "en")
        for i in 0..<transport.requests.count { #expect((transport.query("q", at: i) ?? "").utf8.count <= 440) }
        #expect(result[0].replacingOccurrences(of: "T(", with: "").replacingOccurrences(of: ")", with: "") == text, "nothing lost, nothing added")
    }

    @Test func linesKeepTheirBreaks() async throws {
        let result = try await MyMemoryTranslator(transport: FakeTransport()).translate(["One\nTwo\n\nThree"], from: "en", to: "fr")
        #expect(result == ["T(One)\nT(Two)\n\nT(Three)"])
    }

    @Test func aWordLongerThanTheLimitIsStillCut() {
        let chunks = MyMemoryTranslator.chunks(of: String(repeating: "a", count: 1000), maxBytes: 440)
        #expect(chunks.count == 3)
        #expect(chunks.allSatisfy { $0.text.utf8.count <= 440 })
        #expect(chunks.map(\.text).joined() == String(repeating: "a", count: 1000))
    }

    @Test func htmlEntitiesInTheAnswerAreDecoded() async throws {
        let transport = FakeTransport()
        transport.handler = { _ in (200, FakeTransport.json("It&#39;s &quot;fine&quot; &amp; done &#8217; &#x2019;")) }
        let result = try await MyMemoryTranslator(transport: transport).translate(["x1"], from: "en", to: "fr")
        #expect(result == ["It's \"fine\" & done ’ ’"])
        #expect(MyMemoryTranslator.decodeEntities("&amp;lt;") == "&lt;")
    }

    @Test func aUsedUpDailyAllowanceIsExplained() async {
        for body in [FakeTransport.json("x", quotaFinished: true), FakeTransport.json("MYMEMORY WARNING: YOU USED ALL AVAILABLE FREE TRANSLATIONS FOR TODAY. NEXT AVAILABLE IN 10 HOURS")] {
            let transport = FakeTransport()
            transport.handler = { _ in (200, body) }
            await #expect(throws: OnlineTranslationError.dailyLimitReached) { _ = try await MyMemoryTranslator(transport: transport).translate(["Hello"], from: "en", to: "fr") }
        }
        let limited = FakeTransport()
        limited.handler = { _ in (429, "") }
        await #expect(throws: OnlineTranslationError.rateLimited) { _ = try await MyMemoryTranslator(transport: limited).translate(["Hello"], from: "en", to: "fr") }
    }

    @Test func offlineAndServerProblemsHaveOwnMessages() async {
        let offline = FakeTransport()
        offline.handler = { _ in throw URLError(.notConnectedToInternet) }
        await #expect(throws: OnlineTranslationError.offline) { _ = try await MyMemoryTranslator(transport: offline).translate(["Hello"], from: "en", to: "fr") }
        let down = FakeTransport()
        down.handler = { _ in (503, "<html>down</html>") }
        await #expect(throws: OnlineTranslationError.server(503)) { _ = try await MyMemoryTranslator(transport: down).translate(["Hello"], from: "en", to: "fr") }
        let garbage = FakeTransport()
        garbage.handler = { _ in (200, "not json") }
        await #expect(throws: OnlineTranslationError.badAnswer) { _ = try await MyMemoryTranslator(transport: garbage).translate(["Hello"], from: "en", to: "fr") }
        #expect(OnlineTranslationError.offline.localizedDescription.contains("internet"))
    }

    @Test func aRefusalFromTheServiceShowsItsOwnReason() async {
        let transport = FakeTransport()
        transport.handler = { _ in (200, "{\"responseData\":{\"translatedText\":\"\"},\"responseStatus\":403,\"responseDetails\":\"INVALID LANGUAGE PAIR\"}") }
        do {
            _ = try await MyMemoryTranslator(transport: transport).translate(["Hello"], from: "en", to: "zz")
            Issue.record("expected an error")
        } catch { #expect(error.localizedDescription.lowercased().contains("invalid language pair")) }
    }

    @Test func aFailureInOneRequestFailsTheWholeTranslationRatherThanReturningHalf() async {
        let transport = FakeTransport()
        transport.handler = { request in
            let q = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!.first { $0.name == "q" }!.value!
            if q == "Bad" { return (429, "") }
            return (200, FakeTransport.json("ok"))
        }
        await #expect(throws: OnlineTranslationError.rateLimited) {
            _ = try await MyMemoryTranslator(transport: transport).translate(["Good", "Bad", "Fine"], from: "en", to: "fr")
        }
    }

    @Test func manyLinesAreAskedWithALimitedNumberAtOnce() async throws {
        final class Counter: @unchecked Sendable { var now = 0, peak = 0; let lock = NSLock()
            func enter() { lock.lock(); now += 1; peak = max(peak, now); lock.unlock() }
            func leave() { lock.lock(); now -= 1; lock.unlock() } }
        let counter = Counter()
        struct Slow: HTTPTransport {
            let counter: Counter
            func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
                counter.enter(); defer { counter.leave() }
                try await Task.sleep(nanoseconds: 20_000_000)
                return (Data(FakeTransport.json("ok").utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
        }
        let texts = (0..<24).map { "line \($0)" }
        let result = try await MyMemoryTranslator(transport: Slow(counter: counter)).translate(texts, from: "en", to: "fr")
        #expect(result.count == 24 && result.allSatisfy { $0 == "ok" })
        #expect(counter.peak <= MyMemoryTranslator.parallelRequests, "at most \(MyMemoryTranslator.parallelRequests) requests at once (saw \(counter.peak))")
    }
}
