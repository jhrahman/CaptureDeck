import Foundation
import Testing
@testable import StudioEngine

struct RecentVideosTests {
    private func make() throws -> (RecentVideos, URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("recent-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (RecentVideos(file: folder.appendingPathComponent("recent.json")), folder)
    }

    private func video(_ name: String, in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data("x".utf8).write(to: url)
        return url
    }

    @Test func newestFirstAndEachVideoOnlyOnce() throws {
        let (recents, folder) = try make()
        let (a, b) = (try video("a.mov", in: folder), try video("b.mp4", in: folder))
        recents.add(a, date: Date(timeIntervalSince1970: 100))
        recents.add(b, date: Date(timeIntervalSince1970: 200))
        recents.add(a, date: Date(timeIntervalSince1970: 300))
        #expect(recents.items().map(\.title) == ["a", "b"])
        #expect(recents.items().first?.date == Date(timeIntervalSince1970: 300))
    }

    @Test func onlyTheNewestTwelveAreKept() throws {
        let (recents, folder) = try make()
        for index in 0..<15 { recents.add(try video("v\(index).mov", in: folder)) }
        let titles = recents.items().map(\.title)
        #expect(titles.count == RecentVideos.limit && titles.first == "v14" && titles.last == "v3")
    }

    @Test func aVideoThatWasDeletedDropsOutByItself() throws {
        let (recents, folder) = try make()
        let (a, b) = (try video("a.mov", in: folder), try video("b.mov", in: folder))
        recents.add(a); recents.add(b)
        try FileManager.default.removeItem(at: a)
        #expect(recents.items().map(\.title) == ["b"])
    }

    @Test func clearingEmptiesItAndAMissingOrBrokenFileIsJustEmpty() throws {
        let (recents, folder) = try make()
        #expect(recents.items().isEmpty)
        recents.add(try video("a.mov", in: folder))
        recents.clear()
        #expect(recents.items().isEmpty)
        try Data("not json".utf8).write(to: recents.file)
        #expect(recents.items().isEmpty)
        recents.add(try video("b.mov", in: folder))                 // and it recovers on the next write
        #expect(recents.items().map(\.title) == ["b"])
    }
}
