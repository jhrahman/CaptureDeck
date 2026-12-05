import CryptoKit
import Foundation
import Network
import Cloud

/// A tiny S3 look-alike on 127.0.0.1 for end-to-end tests. It reads each upload as a stream (never keeping the body), hashes it,
/// recomputes the AWS signature from what arrived, and answers 200 or 403 as a real service would.
final class LoopbackS3Server: @unchecked Sendable {
    struct Request: Sendable {
        let method: String
        let path: String
        let headers: [String: String]
        let bodyBytes: Int
        let bodyHash: String
        let signatureValid: Bool
        let hashHeaderMatchesBody: Bool
    }

    private let queue = DispatchQueue(label: "loopback-s3")
    private let lock = NSLock()
    private var requests: [Request] = []
    private var listener: NWListener?
    private let accessKey: String
    private let secretKey: String

    init(accessKey: String, secretKey: String) {
        self.accessKey = accessKey
        self.secretKey = secretKey
    }

    var received: [Request] { lock.withLock { requests } }

    /// Starts listening and returns the port.
    func start() async throws -> UInt16 {
        let listener = try NWListener(using: .tcp, on: .any)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        return try await withCheckedThrowingContinuation { continuation in
            let once = Once()
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: if once.fire(), let port = listener.port?.rawValue { continuation.resume(returning: port) }
                case .failed(let error): if once.fire() { continuation.resume(throwing: error) }
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }

    func stop() { listener?.cancel() }

    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        func fire() -> Bool { lock.withLock { if done { return false }; done = true; return true } }
    }

    // MARK: Connection

    private final class Exchange: @unchecked Sendable {
        var head = Data()
        var headParsed = false
        var method = "", path = ""
        var headers: [String: String] = [:]
        var expected = 0
        var got = 0
        var hasher = SHA256()
    }

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        read(connection, Exchange())
    }

    private func read(_ connection: NWConnection, _ x: Exchange) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                if !x.headParsed {
                    x.head.append(data)
                    if let end = x.head.range(of: Data("\r\n\r\n".utf8)) {
                        self.parseHead(x, upTo: end.lowerBound)
                        let rest = x.head.subdata(in: end.upperBound..<x.head.count)
                        x.head = Data()
                        x.headParsed = true
                        self.body(x, rest)
                    }
                } else {
                    self.body(x, data)
                }
                if x.headParsed && x.got >= x.expected { self.finish(connection, x); return }
            }
            if error != nil || isComplete { connection.cancel(); return }
            self.read(connection, x)
        }
    }

    private func parseHead(_ x: Exchange, upTo end: Data.Index) {
        let text = String(decoding: x.head.subdata(in: 0..<end), as: UTF8.self)
        var lines = text.components(separatedBy: "\r\n")
        let first = lines.removeFirst().split(separator: " ")
        x.method = first.first.map(String.init) ?? ""
        x.path = first.count > 1 ? String(first[1]) : ""
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            x.headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        x.expected = Int(x.headers["content-length"] ?? "0") ?? 0
    }

    private func body(_ x: Exchange, _ data: Data) {
        guard !data.isEmpty else { return }
        x.hasher.update(data: data)
        x.got += data.count
    }

    private func finish(_ connection: NWConnection, _ x: Exchange) {
        let bodyHash = x.hasher.finalize().map { String(format: "%02x", $0) }.joined()
        let claimed = x.headers["x-amz-content-sha256"] ?? ""
        let valid = signatureIsValid(x, payloadHash: claimed)
        lock.withLock {
            requests.append(Request(method: x.method, path: x.path, headers: x.headers, bodyBytes: x.got, bodyHash: bodyHash,
                                    signatureValid: valid, hashHeaderMatchesBody: claimed == bodyHash || x.got == 0))
        }
        let ok = valid && (claimed == bodyHash || x.got == 0)
        let payload = ok ? "" : "<Error><Code>SignatureDoesNotMatch</Code><Message>The request signature we calculated does not match the signature you provided.</Message></Error>"
        let reply = "HTTP/1.1 \(ok ? "200 OK" : "403 Forbidden")\r\nContent-Length: \(payload.utf8.count)\r\nConnection: close\r\n\r\n\(payload)"
        connection.send(content: Data(reply.utf8), completion: .contentProcessed { _ in connection.cancel() })
    }

    /// Recomputes the signature the way S3 does, from the request as received.
    private func signatureIsValid(_ x: Exchange, payloadHash: String) -> Bool {
        guard let auth = x.headers["authorization"], let date = x.headers["x-amz-date"],
              let signedPart = auth.components(separatedBy: "SignedHeaders=").last?.components(separatedBy: ",").first,
              let credential = auth.components(separatedBy: "Credential=").last?.components(separatedBy: ",").first else { return false }
        let scope = credential.split(separator: "/").map(String.init)
        guard scope.count == 5, scope[0] == accessKey else { return false }
        var signed: [String: String] = [:]
        for name in signedPart.split(separator: ";").map(String.init) { signed[name] = x.headers[name] ?? "" }
        let expected = SigV4.authorization(method: x.method, path: x.path, headers: signed, payloadHash: payloadHash, amzDate: date,
                                           region: scope[2], service: scope[3], accessKey: accessKey, secretKey: secretKey)
        return expected == auth
    }
}
