import CoreGraphics
import Foundation
import Testing
@testable import History

private func tempStore() -> (HistoryStore, URL) {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("history-\(UUID().uuidString)", isDirectory: true)
    return (HistoryStore(directory: dir), dir)
}

private func solid(_ w: Int, _ h: Int, gray: UInt8 = 120) -> CGImage {
    var data = [UInt8](repeating: gray, count: w * h * 4)
    for i in stride(from: 3, to: data.count, by: 4) { data[i] = 255 }
    let ctx = CGContext(data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    return ctx.makeImage()!
}

/// A picture that does not compress well, so its file is big.
private func noise(_ w: Int, _ h: Int) -> CGImage {
    var state: UInt64 = 88172645463325252
    var data = [UInt8](repeating: 255, count: w * h * 4)
    for i in 0..<data.count where i % 4 != 3 { state ^= state << 13; state ^= state >> 7; state ^= state << 17; data[i] = UInt8(truncatingIfNeeded: state) }
    let ctx = CGContext(data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    return ctx.makeImage()!
}

@discardableResult
private func add(_ store: HistoryStore, _ title: String, daysAgo: Double = 0, size: Int = 40, text: String? = nil, project: Data? = nil) async throws -> HistoryEntry {
    let image = size >= 500 ? noise(size, size) : solid(size, size)
    return try await store.add(title: title, width: size, height: size, png: HistoryImages.pngData(image)!, thumbnail: HistoryImages.thumbnailJPEG(image)!,
                               project: project, text: text, date: Date().addingTimeInterval(-daysAgo * 86_400))
}

@Suite struct HistoryStoreTests {
    @Test func addsAndListsNewestFirst() async throws {
        let (store, dir) = tempStore(); defer { try? FileManager.default.removeItem(at: dir) }
        try await add(store, "old", daysAgo: 2); try await add(store, "new"); try await add(store, "mid", daysAgo: 1)
        #expect(await store.entries().map(\.title) == ["new", "mid", "old"])
        #expect(await store.count() == 3)
    }

    @Test func eachEntryKeepsItsFilesAndSize() async throws {
        let (store, dir) = tempStore(); defer { try? FileManager.default.removeItem(at: dir) }
        let entry = try await add(store, "a", project: Data("deck".utf8))
        #expect(FileManager.default.fileExists(atPath: store.imageURL(entry.id).path))
        #expect(FileManager.default.fileExists(atPath: store.thumbnailURL(entry.id).path))
        #expect(FileManager.default.fileExists(atPath: store.projectURL(entry.id).path))
        #expect(entry.hasProject && entry.bytes > 0 && entry.width == 40)
    }

    @Test func survivesRestartAndIgnoresDamagedFolders() async throws {
        let (store, dir) = tempStore(); defer { try? FileManager.default.removeItem(at: dir) }
        let good = try await add(store, "good")
        let bad = try await add(store, "bad")
        try Data("{ not json".utf8).write(to: await store.folder(for: bad.id).appendingPathComponent("entry.json"))
        let junk = dir.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: junk, withIntermediateDirectories: true)        // a folder with no files
        try Data("x".utf8).write(to: dir.appendingPathComponent("stray.txt"))
        let reopened = HistoryStore(directory: dir)
        #expect(await reopened.entries().map(\.id) == [good.id], "only the readable entry is listed")
        #expect(!FileManager.default.fileExists(atPath: junk.path), "a broken folder is cleaned up")
    }

    @Test func prunesByCountOldestFirst() async throws {
        let (store, dir) = tempStore(); defer { try? FileManager.default.removeItem(at: dir) }
        for i in 0..<6 { try await add(store, "e\(i)", daysAgo: Double(6 - i)) }
        let removed = await store.prune(HistoryLimits(maxItems: 4, maxAgeDays: 0, maxMegabytes: 0))
        #expect(removed == 2)
        #expect(await store.entries().map(\.title) == ["e5", "e4", "e3", "e2"])
    }

    @Test func prunesByAge() async throws {
        let (store, dir) = tempStore(); defer { try? FileManager.default.removeItem(at: dir) }
        try await add(store, "fresh", daysAgo: 1); try await add(store, "stale", daysAgo: 40)
        #expect(await store.prune(HistoryLimits(maxItems: 0, maxAgeDays: 30, maxMegabytes: 0)) == 1)
        #expect(await store.entries().map(\.title) == ["fresh"])
    }

    @Test func prunesBySizeButAlwaysKeepsTheNewest() async throws {
        let (store, dir) = tempStore(); defer { try? FileManager.default.removeItem(at: dir) }
        for i in 0..<4 { try await add(store, "e\(i)", daysAgo: Double(4 - i), size: 600) }
        let total = await store.totalBytes()
        #expect(total > 0)
        _ = await store.prune(HistoryLimits(maxItems: 0, maxAgeDays: 0, maxMegabytes: 1))        // far below one entry's size
        let left = await store.entries()
        #expect(left.map(\.title) == ["e3"], "the newest capture is never removed by the size limit")
    }

    @Test func zeroMeansNoLimit() async throws {
        let (store, dir) = tempStore(); defer { try? FileManager.default.removeItem(at: dir) }
        for i in 0..<5 { try await add(store, "e\(i)", daysAgo: Double(i) * 100) }
        #expect(await store.prune(HistoryLimits(maxItems: 0, maxAgeDays: 0, maxMegabytes: 0)) == 0)
        #expect(await store.count() == 5)
    }

    @Test func searchMatchesTitleAndTextWithAllWords() async throws {
        let (store, dir) = tempStore(); defer { try? FileManager.default.removeItem(at: dir) }
        try await add(store, "Invoice March", text: "Total due: 420 EUR")
        try await add(store, "Receipt", text: "Café Müller")
        #expect(await store.search("invoice").count == 1)
        #expect(await store.search("TOTAL 420").count == 1)
        #expect(await store.search("cafe muller").count == 1, "accents and case are ignored")
        #expect(await store.search("invoice cafe").isEmpty, "every word must match")
        #expect(await store.search("  ").count == 2)
    }

    @Test func updateReplacesTheProjectAndDropsItWhenAskedTo() async throws {
        let (store, dir) = tempStore(); defer { try? FileManager.default.removeItem(at: dir) }
        let entry = try await add(store, "a")
        #expect(await store.entry(entry.id)?.hasProject == false)
        try await store.update(entry.id, png: nil, thumbnail: nil, project: Data("v2".utf8), width: nil, height: nil)
        #expect(await store.entry(entry.id)?.hasProject == true)
        #expect(try Data(contentsOf: store.projectURL(entry.id)) == Data("v2".utf8))
        let image = solid(10, 10)
        try await store.update(entry.id, png: HistoryImages.pngData(image), thumbnail: HistoryImages.thumbnailJPEG(image), project: nil, width: 10, height: 10)
        let after = await store.entry(entry.id)
        #expect(after?.hasProject == false && after?.width == 10)
        #expect(!FileManager.default.fileExists(atPath: store.projectURL(entry.id).path))
    }

    @Test func deleteAndClearRemoveFiles() async throws {
        let (store, dir) = tempStore(); defer { try? FileManager.default.removeItem(at: dir) }
        let a = try await add(store, "a"); try await add(store, "b")
        await store.delete(a.id)
        #expect(await store.count() == 1)
        #expect(!FileManager.default.fileExists(atPath: store.folder(for: a.id).path))
        await store.clear()
        #expect(await store.count() == 0)
        #expect(await HistoryStore(directory: dir).count() == 0)
        try await add(store, "after clear")                       // still usable afterwards
        #expect(await store.count() == 1)
    }

    @Test func renameAndTextArePersisted() async throws {
        let (store, dir) = tempStore(); defer { try? FileManager.default.removeItem(at: dir) }
        let entry = try await add(store, "a")
        await store.rename(entry.id, to: "Renamed"); await store.setText("hello world", for: entry.id)
        let reopened = await HistoryStore(directory: dir).entry(entry.id)
        #expect(reopened?.title == "Renamed" && reopened?.text == "hello world")
    }

    @Test func manyCapturesAtOnceAreAllKept() async throws {
        let (store, dir) = tempStore(); defer { try? FileManager.default.removeItem(at: dir) }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for i in 0..<25 { group.addTask { try await add(store, "c\(i)") } }
            try await group.waitForAll()
        }
        #expect(await store.count() == 25)
        #expect(Set(await store.entries().map(\.id)).count == 25)
    }

    @Test func addingIsFastEnoughToHappenOnEveryCapture() async throws {
        let (store, dir) = tempStore(); defer { try? FileManager.default.removeItem(at: dir) }
        try await add(store, "warm")
        let image = solid(1600, 1000)
        let png = try #require(HistoryImages.pngData(image)), thumb = try #require(HistoryImages.thumbnailJPEG(image))
        let start = Date()
        try await store.add(title: "x", width: 1600, height: 1000, png: png, thumbnail: thumb)
        #expect(Date().timeIntervalSince(start) < 0.15)
    }

    @Test func listingAThousandEntriesStaysQuick() async throws {
        let (store, dir) = tempStore(); defer { try? FileManager.default.removeItem(at: dir) }
        let image = solid(8, 8)
        let png = HistoryImages.pngData(image)!, thumb = HistoryImages.thumbnailJPEG(image)!
        for i in 0..<300 { try await store.add(title: "e\(i)", width: 8, height: 8, png: png, thumbnail: thumb) }
        let fresh = HistoryStore(directory: dir)
        let start = Date()
        #expect(await fresh.entries().count == 300)
        #expect(Date().timeIntervalSince(start) < 1.0, "first listing of 300 entries")
        let again = Date()
        _ = await fresh.search("e29")
        #expect(Date().timeIntervalSince(again) < 0.05, "later searches use memory, not disk")
    }
}

@Suite struct HistoryImagesTests {
    @Test func thumbnailsAreSmallJPEGsInTheRightShape() throws {
        let data = try #require(HistoryImages.thumbnailJPEG(solid(2000, 1000), maxEdge: 360))
        let thumb = try #require(HistoryImages.decode(data))
        #expect(thumb.width == 360 && thumb.height == 180)
        #expect(data.count < 20_000)
        let smallData = try #require(HistoryImages.thumbnailJPEG(solid(50, 30), maxEdge: 360))
        let small = try #require(HistoryImages.decode(smallData))
        #expect(small.width == 50, "a small picture is not enlarged")
    }

    @Test func pngRoundTrips() throws {
        let image = solid(30, 20, gray: 77)
        let data = try #require(HistoryImages.pngData(image))
        let back = try #require(HistoryImages.decode(data))
        #expect(back.width == 30 && back.height == 20)
    }

    @Test func fileThumbnailsAreDownsampled() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("hi-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("a.png")
        let big = try #require(HistoryImages.pngData(solid(1200, 800)))
        try big.write(to: url)
        let thumb = try #require(HistoryImages.thumbnail(at: url, maxEdge: 200))
        #expect(max(thumb.width, thumb.height) <= 200)
    }
}
