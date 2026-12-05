import Foundation
import Testing
@testable import EditorEngine

@Suite struct EmojiCatalogTests {
    @Test func hasAtLeastThreeHundredUniqueEmoji() {
        let all = EmojiCatalog.all
        #expect(all.count >= 300)
        #expect(Set(all.map(\.emoji)).count == all.count, "an emoji is listed twice")
        #expect(all.allSatisfy { !$0.name.isEmpty })
    }

    @Test func everyCategoryHasEmoji() {
        for category in EmojiCatalog.Category.allCases { #expect(!EmojiCatalog.entries(in: category).isEmpty, "\(category.title) is empty") }
    }

    @Test func searchRanksNamePrefixFirst() {
        let results = EmojiCatalog.search("check")
        #expect(results.first?.emoji == "✅")
        #expect(results.contains { $0.emoji == "☑️" })
    }

    @Test func searchFindsByKeywordAndIgnoresCase() {
        #expect(EmojiCatalog.search("LOL").contains { $0.emoji == "😂" })
        #expect(EmojiCatalog.search("bug").contains { $0.emoji == "🐛" })
    }

    @Test func severalWordsMustAllMatch() {
        let results = EmojiCatalog.search("red heart")
        #expect(results.first?.emoji == "❤️")
        #expect(EmojiCatalog.search("red zzzzqq").isEmpty)
    }

    @Test func emptyQueryReturnsNothing() {
        #expect(EmojiCatalog.search("").isEmpty)
        #expect(EmojiCatalog.search("   ").isEmpty)
    }

    @Test func quickRowIsAvailableAndBounded() {
        #expect(EmojiCatalog.quick(count: 0).isEmpty)
        #expect(EmojiCatalog.quick(count: 12).count == 12)
        #expect(EmojiCatalog.quick(count: 999).count <= 24)
        #expect(EmojiCatalog.quick(count: 24).count == 24, "a quick emoji is missing from the catalog")
    }

    @Test func skinToneIsAppliedOnlyWhereItBelongs() throws {
        let thumbs = try #require(EmojiCatalog.entry(for: "👍"))
        #expect(EmojiCatalog.applying(.none, to: thumbs) == "👍")
        #expect(EmojiCatalog.applying(.dark, to: thumbs) == "👍\u{1F3FF}")
        let fire = try #require(EmojiCatalog.entry(for: "🔥"))
        #expect(EmojiCatalog.applying(.dark, to: fire) == "🔥")
        let victory = try #require(EmojiCatalog.entry(for: "✌️"))
        #expect(EmojiCatalog.applying(.light, to: victory) == "✌\u{1F3FB}")
    }

    @Test func searchIsFastEnoughToRunOnEveryKeystroke() {
        _ = EmojiCatalog.search("a")                       // build the index
        let start = Date()
        for query in ["s", "sm", "hea", "check", "red", "x"] { _ = EmojiCatalog.search(query) }
        #expect(Date().timeIntervalSince(start) < 0.1, "six searches should take well under 16 ms each")
    }
}

@Suite struct RecentStampsTests {
    @Test func newestFirstWithoutRepeats() {
        var recents = RecentStamps(limit: 3)
        recents.record(.emoji("🔥")); recents.record(.symbol("check")); recents.record(.emoji("🔥"))
        #expect(recents.items == [.emoji("🔥"), .symbol("check")])
    }

    @Test func respectsTheLimitAndShrinks() {
        var recents = RecentStamps(limit: 2)
        for e in ["1", "2", "3"] { recents.record(.emoji(e)) }
        #expect(recents.items == [.emoji("3"), .emoji("2")])
        recents.limit = 1
        #expect(recents.items == [.emoji("3")])
    }

    @Test func zeroTurnsRecentsOffAndLimitIsClamped() {
        var recents = RecentStamps(limit: 0)
        recents.record(.emoji("🔥"))
        #expect(recents.items.isEmpty)
        #expect(RecentStamps(limit: 9999).limit == RecentStamps.maxLimit)
        #expect(RecentStamps(limit: -4).limit == 0)
    }

    @Test func picturesAreNotListed() {
        var recents = RecentStamps(limit: 5)
        recents.record(.image(Data([1, 2, 3])))
        #expect(recents.items.isEmpty)
    }

    @Test func roundTripsThroughJSONAndSurvivesGarbage() {
        var recents = RecentStamps(limit: 5)
        recents.record(.emoji("🚀")); recents.record(.symbol("flag"))
        #expect(RecentStamps(json: recents.json, limit: 5) == recents)
        #expect(RecentStamps(json: "not json", limit: 5).items.isEmpty)
        recents.clear()
        #expect(recents.items.isEmpty)
    }
}

@Suite struct CustomStampStoreTests {
    private func store() -> CustomStampStore {
        CustomStampStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("stamps-\(UUID().uuidString)", isDirectory: true))
    }

    @Test func addListAndRemove() {
        let store = store()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        #expect(store.all().isEmpty)
        let a = Data([1, 2, 3]), b = Data([4, 5, 6])
        #expect(store.add(a)); #expect(store.add(b))
        #expect(Set(store.all()) == [a, b])
        store.remove(a)
        #expect(store.all() == [b])
    }

    @Test func samePictureIsKeptOnce() {
        let store = store()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        store.add(Data([9, 9])); store.add(Data([9, 9]))
        #expect(store.all().count == 1)
    }

    @Test func migratesAnEarlierVersionsPictures() {
        let store = store()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        #expect(store.migrate([Data([1]), Data([2])]))
        #expect(store.all().count == 2)
    }
}
