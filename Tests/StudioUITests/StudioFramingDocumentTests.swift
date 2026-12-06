import AVFoundation
import EditorEngine
import Foundation
import StudioEngine
import Testing
@testable import StudioUI

@MainActor
struct StudioFramingDocumentTests {
    @Test func aBackgroundShowsInThePreviewIsKeptAndComesBackWhenTheVideoIsOpenedAgain() async throws {
        let store = StudioProjectStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("studioui-frame-\(UUID().uuidString)"))
        let document = try await openDocument(store: store)
        #expect(document.framing == nil && !document.hasEdits)
        #expect(document.player.currentItem?.videoComposition == nil)

        let look = BeautifyStyle.looks[2].style
        document.setFraming(look)
        #expect(document.framing == look && document.hasEdits)
        #expect(await waitUntil { document.player.currentItem?.videoComposition != nil && !document.isUpdating })
        let size = try #require(document.player.currentItem?.videoComposition?.renderSize)
        #expect(size == StudioFraming.outputSize(forVideo: DemoClip.size, style: look))
        #expect(document.estimatedExportBytes != nil && !document.estimateIsExact)

        document.close()
        let again = StudioDocument(store: store)
        again.load(url: try #require(document.sourceURL))
        #expect(await waitUntil { again.isLoaded })
        #expect(again.framing == look)

        again.setFraming(nil)
        #expect(await waitUntil { again.player.currentItem?.videoComposition == nil && !again.isUpdating })
        #expect(again.estimateIsExact)
    }

    @Test func aPlainStyleCountsAsNoBackgroundAndResetAllRemovesIt() async throws {
        let document = try await openDocument()
        document.setFraming(BeautifyStyle())
        #expect(document.framing == nil)
        document.setFraming(BeautifyStyle.looks[1].style)
        document.resetAllEdits()
        #expect(document.framing == nil && !document.hasEdits)
    }

    @Test func aFramedVideoExportsFromTheDocumentAtTheFramedSize() async throws {
        let document = try await openDocument()
        let look = BeautifyStyle.looks[1].style
        document.setFraming(look)
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("studioui-framed-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: out) }
        document.export(to: out)
        #expect(await waitUntil { if case .done = document.exportState { true } else { false } })
        let track = try #require(try await AVURLAsset(url: out).loadTracks(withMediaType: .video).first)
        #expect(try await track.load(.naturalSize) == StudioFraming.outputSize(forVideo: DemoClip.size, style: look))
    }
}
