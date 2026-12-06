import Foundation
import Testing
@testable import StudioEngine

struct StudioAssetsTests {
    @Test func aVideoGetsItsOwnAssetsFolderThatGoesAwayWithItsProject() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("studio-assets-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = StudioProjectStore(directory: dir)
        let a = URL(fileURLWithPath: "/tmp/a.mp4"), b = URL(fileURLWithPath: "/tmp/b.mp4")
        let folder = store.assetsDirectory(for: a)
        #expect(folder.pathExtension == "assets" && folder != store.assetsDirectory(for: b))
        try Data([1]).write(to: folder.appendingPathComponent("cursor.bin"))
        #expect(store.assetsDirectory(for: a) == folder && FileManager.default.fileExists(atPath: folder.appendingPathComponent("cursor.bin").path))
        store.forget(for: a)
        #expect(!FileManager.default.fileExists(atPath: folder.path) && FileManager.default.fileExists(atPath: store.assetsDirectory(for: b, create: false).path))
    }
}
