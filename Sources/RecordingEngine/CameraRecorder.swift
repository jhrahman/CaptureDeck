@preconcurrency import AVFoundation
import CoreMedia
import Foundation

public struct Camera: Sendable, Equatable {
    public let id: String
    public let name: String

    public static func available() -> [Camera] {
        let types: [AVCaptureDevice.DeviceType]
        if #available(macOS 14.0, *) { types = [.builtInWideAngleCamera, .external, .continuityCamera] } else { types = [.builtInWideAngleCamera, .externalUnknown] }
        return AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video, position: .unspecified).devices
            .map { Camera(id: $0.uniqueID, name: $0.localizedName) }
    }
}

/// Records the camera into its own movie while the screen is recorded, so Studio can place, resize and hide it afterwards.
/// Nothing is opened until `start`, and the camera is released as soon as `stop` returns.
public final class CameraRecorder: NSObject, AVCaptureFileOutputRecordingDelegate, @unchecked Sendable {
    private let session = AVCaptureSession()
    private let output = AVCaptureMovieFileOutput()
    private let lock = NSLock()
    private var startedContinuation: CheckedContinuation<Double, Error>?
    private var finishedContinuation: CheckedContinuation<URL?, Never>?
    private var failure: Error?

    /// Where the camera file for a screen recording is kept: right beside it.
    public static func file(for movie: URL) -> URL { movie.deletingPathExtension().appendingPathExtension("camera.mov") }

    public static func requestAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .video)
        default: return false
        }
    }

    public init(deviceID: String?) throws {
        super.init()
        let chosen = deviceID.flatMap { AVCaptureDevice(uniqueID: $0) }
        guard let device = chosen ?? AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else {
            throw RecordingError.writer("No camera is available.")
        }
        session.beginConfiguration()
        session.sessionPreset = session.canSetSessionPreset(.hd1280x720) ? .hd1280x720 : .high          // a small bubble does not need more
        session.addInput(input)
        guard session.canAddOutput(output) else { throw RecordingError.writer("The camera cannot be used.") }
        session.addOutput(output)
        session.commitConfiguration()
    }

    /// Starts recording to `url`. Returns the host-clock time (seconds) the first frame was being written, to line it up with the screen.
    public func start(to url: URL) async throws -> Double {
        try? FileManager.default.removeItem(at: url)
        session.startRunning()
        return try await withCheckedThrowingContinuation { continuation in
            lock.withLock { startedContinuation = continuation }
            output.startRecording(to: url, recordingDelegate: self)
        }
    }

    public func pause() { if output.isRecording { output.pauseRecording() } }
    public func resume() { if output.isRecording { output.resumeRecording() } }

    /// Stops and returns the file, or nil if nothing was kept.
    public func stop() async -> URL? {
        guard output.isRecording else { session.stopRunning(); return nil }
        let url = await withCheckedContinuation { (continuation: CheckedContinuation<URL?, Never>) in
            lock.withLock { finishedContinuation = continuation }
            output.stopRecording()
        }
        session.stopRunning()
        return url
    }

    public func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL, from connections: [AVCaptureConnection]) {
        let now = CMClockGetTime(CMClockGetHostTimeClock()).seconds
        lock.withLock { startedContinuation.take() }?.resume(returning: now)
    }

    public func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: Error?) {
        let kept = (error == nil || (error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool == true) && FileManager.default.fileExists(atPath: outputFileURL.path)
        lock.withLock { (startedContinuation.take(), finishedContinuation.take()) }.1?.resume(returning: kept ? outputFileURL : nil)
        if !kept { try? FileManager.default.removeItem(at: outputFileURL) }
    }
}

private extension Optional {
    mutating func take() -> Wrapped? { defer { self = nil }; return self }
}
