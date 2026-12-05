import Foundation
@testable import Cloud

/// A stand-in for the network. `handler` plays the server and sees every request.
final class FakeTransport: CloudTransport, @unchecked Sendable {
    struct Call { let request: URLRequest; let body: UploadPayload? }

    private let lock = NSLock()
    private var recorded: [Call] = []
    var handler: @Sendable (URLRequest, UploadPayload?) -> (Int, Data)

    init(_ handler: @escaping @Sendable (URLRequest, UploadPayload?) -> (Int, Data) = { _, _ in (200, Data()) }) { self.handler = handler }

    var calls: [Call] { lock.withLock { recorded } }

    func send(_ request: URLRequest, body: UploadPayload?, progress: (@Sendable (Double) -> Void)?) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { recorded.append(Call(request: request, body: body)) }
        let (status, data) = handler(request, body)
        progress?(1)
        return (data, HTTPURLResponse(url: request.url ?? URL(string: "https://example.com")!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}

func json(_ object: Any) -> Data { (try? JSONSerialization.data(withJSONObject: object)) ?? Data() }

func bodyData(_ body: UploadPayload?) -> Data {
    switch body {
    case .data(let data): return data
    case .file(let url): return (try? Data(contentsOf: url)) ?? Data()
    case .none: return Data()
    }
}

let fixedDate = Date(timeIntervalSince1970: 1_796_465_700)   // 2026-12-05T10:15:00Z
