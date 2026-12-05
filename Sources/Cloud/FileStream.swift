import Darwin
import Foundation

/// Reads a file in pieces through one reused buffer, so a multi-gigabyte recording never costs more than a megabyte of memory.
/// (`FileHandle.read` hands back a new autoreleased buffer each time, and those pile up until the surrounding pool drains.)
enum FileStream {
    static func read(_ url: URL, chunkSize: Int = 1 << 20, _ body: (UnsafeRawBufferPointer) throws -> Void) throws {
        let descriptor = open(url.path, O_RDONLY)
        guard descriptor >= 0 else { throw CloudError.rejected("The file could not be read.") }
        defer { close(descriptor) }
        var buffer = [UInt8](repeating: 0, count: chunkSize)
        while true {
            let count = buffer.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress, chunkSize) }
            if count < 0 { throw CloudError.rejected("The file could not be read.") }
            if count == 0 { return }
            try buffer.withUnsafeBytes { try body(UnsafeRawBufferPointer(rebasing: $0[0..<count])) }
        }
    }
}
