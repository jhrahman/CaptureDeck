import Foundation

/// One Vision request at a time. Vision runs on the Neural Engine and GPU, which are shared and limited: several requests started at once
/// (reading text while scanning for faces, say) queue up inside Vision and can stall each other for a long time. Taking turns here is
/// faster overall and never stalls.
public enum VisionGate {
    private static let lock = NSLock()

    public static func perform<T>(_ work: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try work()
    }
}
