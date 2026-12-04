import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// An optional second reader for the scripts Apple's text recognition cannot read: Bengali, Hindi, Sinhala and Tamil, and Urdu exactly
/// (Apple's reads Urdu as Arabic, with some letters wrong). It uses Tesseract (open source) when it is installed on this Mac, with its
/// language files in CaptureDeck's folder (`scripts/install-ocr-languages.sh` sets both up). Nothing is bundled in the app, and the
/// picture never leaves the Mac: the program runs locally.
public enum TesseractEngine {
    /// Language identifiers the app uses, and the matching Tesseract names.
    public static let codes: [String: String] = ["bn": "ben", "hi": "hin", "si": "sin", "ta": "tam", "ur": "urd"]

    /// Where the language files live.
    public static var dataDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CaptureDeck/tessdata", isDirectory: true)
    }

    public static var executableURL: URL? {
        ["/opt/homebrew/bin/tesseract", "/usr/local/bin/tesseract", "/opt/local/bin/tesseract"]
            .map { URL(fileURLWithPath: $0) }.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    public static var isInstalled: Bool { executableURL != nil }

    /// Tesseract language names whose files are in the folder.
    public static func installedLanguages(in directory: URL = dataDirectory) -> Set<String> {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return Set(files.filter { $0.hasSuffix(".traineddata") }.map { String($0.dropLast(".traineddata".count)) })
    }

    /// The Tesseract name for an app language, if Tesseract is the one to read it.
    public static func tesseractName(for language: String) -> String? { codes[String(language.prefix { $0 != "-" })] }

    /// Whether `language` can be read right now: the program and that language's file are both there.
    public static func canRead(_ language: String, directory: URL = dataDirectory) -> Bool {
        guard isInstalled, let name = tesseractName(for: language) else { return false }
        return installedLanguages(in: directory).contains(name)
    }

    /// Why a chosen language gives nothing, in words for the user; nil when nothing is missing.
    public static func missingMessage(for language: String, supportedByApple: [String] = TextReadingOptions.supportedLanguages()) -> String? {
        guard let name = tesseractName(for: language) else { return nil }
        if language == TextReadingOptions.urduIdentifier { return nil }                    // Urdu always has Apple's approximate reading
        if supportedByApple.contains(where: { $0.hasPrefix(String(language.prefix { $0 != "-" })) }) { return nil }
        if !isInstalled { return "Reading this language needs Tesseract. Run scripts/install-ocr-languages.sh to add it." }
        if !installedLanguages().contains(name) { return "The language file for this is missing. Run scripts/install-ocr-languages.sh to add it." }
        return nil
    }

    // MARK: Reading

    /// Reads `image` with Tesseract in the given languages (Tesseract names, e.g. ["hin", "eng"]). Slow: call it off the main thread.
    /// Words come back with their places in picture pixels, from the top-left.
    public static func words(in image: CGImage, languages: [String], directory: URL = dataDirectory, timeout: TimeInterval = 90) -> [DetectedWord] {
        guard let executable = executableURL, !languages.isEmpty else { return [] }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("capturedeck-ocr-\(UUID().uuidString)", isDirectory: true)
        guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else { return [] }
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("page.png")
        guard let destination = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil) else { return [] }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return [] }

        // One run at a time: Tesseract already uses several cores, and starting many at once only slows each of them.
        return gate.withLock { () -> [DetectedWord] in
            let process = Process()
            process.executableURL = executable
            // Sparse text finds each word where it is, which suits screenshots and scripts written right to left; the editor puts the
            // words back in reading order itself.
            process.arguments = [file.path, "stdout", "-l", languages.joined(separator: "+"), "--psm", "11", "--tessdata-dir", directory.path,
                                 "-c", "tessedit_create_tsv=1"]
            let output = Pipe()
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            process.standardInput = FileHandle.nullDevice
            let exited = DispatchSemaphore(value: 0)
            process.terminationHandler = { _ in exited.signal() }
            do { try process.run() } catch { return [] }
            // Read while it runs (a full pipe would stall it), and stop it if it takes too long.
            let box = DataBox()
            let read = DispatchSemaphore(value: 0)
            DispatchQueue.global(qos: .userInitiated).async {
                box.data = output.fileHandleForReading.readDataToEndOfFile()
                read.signal()
            }
            if exited.wait(timeout: .now() + timeout) == .timedOut { process.terminate(); return [] }
            _ = read.wait(timeout: .now() + 10)
            return parse(tsv: String(decoding: box.data, as: UTF8.self))
        }
    }

    private static let gate = NSLock()
    private final class DataBox: @unchecked Sendable { var data = Data() }

    /// Words from Tesseract's TSV output (one row per word: level, page, block, paragraph, line, word, left, top, width, height,
    /// confidence, text).
    static func parse(tsv: String) -> [DetectedWord] {
        struct Row { var key: [Int]; var rect: CGRect; var text: String; var confidence: Float }
        var rows: [Row] = []
        for line in tsv.split(separator: "\n").dropFirst() {
            let cells = line.split(separator: "\t", maxSplits: 11, omittingEmptySubsequences: false)
            guard cells.count == 12, cells[0] == "5", let conf = Float(cells[10]), conf >= 0,
                  let left = Double(cells[6]), let top = Double(cells[7]), let w = Double(cells[8]), let h = Double(cells[9]) else { continue }
            let text = String(cells[11]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            rows.append(Row(key: [Int(cells[2]) ?? 0, Int(cells[3]) ?? 0, Int(cells[4]) ?? 0], rect: CGRect(x: left, y: top, width: w, height: h), text: text, confidence: conf / 100))
        }
        var lineRects: [[Int]: CGRect] = [:]
        for row in rows { lineRects[row.key] = lineRects[row.key].map { $0.union(row.rect) } ?? row.rect }
        return rows.map { DetectedWord(text: $0.text, rect: $0.rect, lineRect: lineRects[$0.key] ?? $0.rect, confidence: $0.confidence) }
    }
}
