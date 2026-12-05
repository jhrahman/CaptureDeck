import Foundation

/// What to upload. A file is streamed from disk, never loaded whole, so a large recording does not fill memory.
public enum UploadPayload: Sendable {
    case data(Data)
    case file(URL)
}

/// Where an upload ended up.
public struct CloudLink: Sendable, Equatable {
    public let url: URL
    public let deleteURL: URL?
    public init(url: URL, deleteURL: URL? = nil) {
        self.url = url
        self.deleteURL = deleteURL
    }
}

public enum CloudError: Error, Equatable, Sendable {
    /// Something the user has to fill in first, such as a bucket name.
    case notConfigured(String)
    /// The service answered and said no.
    case rejected(String)
    case network
    case badResponse
    case cancelled

    /// A sentence fit for a message in the interface.
    public var message: String {
        switch self {
        case .notConfigured(let what): what
        case .rejected(let why): why.isEmpty ? "The service refused the upload." : why
        case .network: "Could not reach the service. Check your connection."
        case .badResponse: "The service sent an answer that could not be read."
        case .cancelled: "The upload was cancelled."
        }
    }
}

/// One place files can be uploaded to.
public protocol CloudProvider: Sendable {
    var displayName: String { get }
    /// `name` is the file name with its extension. It may contain `/` for folders where the service has them.
    func upload(_ payload: UploadPayload, name: String, contentType: String, progress: (@Sendable (Double) -> Void)?) async throws -> CloudLink
}

/// The network, behind a seam so tests can stand in for a server.
public protocol CloudTransport: Sendable {
    func send(_ request: URLRequest, body: UploadPayload?, progress: (@Sendable (Double) -> Void)?) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionCloudTransport: CloudTransport {
    public init() {}

    public func send(_ request: URLRequest, body: UploadPayload?, progress: (@Sendable (Double) -> Void)?) async throws -> (Data, HTTPURLResponse) {
        let delegate = ProgressDelegate(progress)
        let result: (Data, URLResponse)
        do {
            switch body {
            case .none: result = try await URLSession.shared.data(for: request, delegate: delegate)
            case .data(let data): result = try await URLSession.shared.upload(for: request, from: data, delegate: delegate)
            case .file(let url): result = try await URLSession.shared.upload(for: request, fromFile: url, delegate: delegate)
            }
        } catch is CancellationError {
            throw CloudError.cancelled
        } catch let error as URLError where error.code == .cancelled {
            throw CloudError.cancelled
        } catch {
            throw CloudError.network
        }
        guard let http = result.1 as? HTTPURLResponse else { throw CloudError.badResponse }
        return (result.0, http)
    }

    private final class ProgressDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let report: (@Sendable (Double) -> Void)?
        init(_ report: (@Sendable (Double) -> Void)?) { self.report = report }

        func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                        totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
            guard let report, totalBytesExpectedToSend > 0 else { return }
            report(min(1, Double(totalBytesSent) / Double(totalBytesExpectedToSend)))
        }
    }
}
