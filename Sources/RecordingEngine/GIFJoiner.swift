import Foundation

/// Joins short animated GIFs of the same size into one. The system's GIF writer holds every frame until the file is finished (gigabytes
/// for half a minute), so a long GIF is written as short pieces, each finished and freed on its own, then put end to end here. Each
/// piece's colour table travels with its frames, so every frame keeps its own colours.
struct GIFJoiner {
    private let handle: FileHandle
    private var started = false

    init(to url: URL) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw RecordingError.export("The GIF could not be created.") }
        handle = try FileHandle(forWritingTo: url)
    }

    /// Adds the frames of `piece`. The first piece also gives the file its header and its "repeat for ever" mark.
    mutating func append(_ piece: Data) throws {
        let bytes = [UInt8](piece)
        var at = 0
        func take(_ count: Int) throws -> ArraySlice<UInt8> {
            guard count >= 0, at + count <= bytes.count else { throw RecordingError.export("The GIF could not be written.") }
            defer { at += count }
            return bytes[at..<at + count]
        }
        /// The data blocks that follow an extension or a picture: a length, that many bytes, until a length of zero.
        func blocks() throws -> [UInt8] {
            var out: [UInt8] = []
            while true {
                let length = try take(1)
                out += length
                if length.first == 0 { return out }
                out += try take(Int(length.first!))
            }
        }

        var header = [UInt8](try take(13))                        // "GIF89a" and the screen's size
        let packed = header[10]
        let table = packed & 0x80 != 0 ? [UInt8](try take(3 << (Int(packed & 7) + 1))) : []
        let first = !started
        var out: [UInt8] = first ? header + table : []
        header = []
        while at < bytes.count {
            let kind = try take(1).first!
            switch kind {
            case 0x3B:                                             // the end of this piece
                try handle.write(contentsOf: Data(out))
                started = true
                return
            case 0x21:
                let label = try take(1).first!
                let body = try blocks()
                if first || label != 0xFF { out += [kind, label] + body }          // the loop mark is only needed once
            case 0x2C:
                var descriptor = [UInt8](try take(9))
                var colours: [UInt8] = []
                if descriptor[8] & 0x80 != 0 {
                    colours = [UInt8](try take(3 << (Int(descriptor[8] & 7) + 1)))
                } else if !first, !table.isEmpty {
                    descriptor[8] = (descriptor[8] & 0x78) | 0x80 | (packed & 7)     // this frame now carries its piece's table
                    colours = table
                }
                out.append(kind)
                out += descriptor
                out += colours
                out += try take(1)                                 // the compression's code size
                out += try blocks()
            default:
                throw RecordingError.export("The GIF could not be written.")
            }
        }
        throw RecordingError.export("The GIF could not be written.")
    }

    func finish() throws {
        try handle.write(contentsOf: Data([0x3B]))
        try handle.close()
    }
}
