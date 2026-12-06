import CoreGraphics
import Testing
@testable import EditorUI

@MainActor
struct PinPlacementTests {
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)

    @Test func aPinGoesBackWhereThePictureWasTakenAndNeverOffTheScreen() {
        let original = CGRect(x: 200, y: 300, width: 400, height: 250)
        #expect(PinnedPicture.frame(forPointSize: CGSize(width: 400, height: 250), original: original, screen: screen) == original)
        let edge = CGRect(x: 1300, y: -40, width: 400, height: 250)
        let kept = PinnedPicture.frame(forPointSize: CGSize(width: 400, height: 250), original: edge, screen: screen)
        #expect(kept.maxX <= 1440 && kept.minY >= 0 && kept.size == edge.size)
    }

    @Test func withoutAPlaceOrAnAbsurdOneItIsCentredAndShrunkToFit() {
        let big = PinnedPicture.frame(forPointSize: CGSize(width: 4000, height: 2000), original: nil, screen: screen)
        #expect(big.width <= 1440 * 0.6 + 1 && big.height <= 900 * 0.6 + 1 && abs(big.midX - 720) < 1 && abs(big.midY - 450) < 1)
        let tiny = PinnedPicture.frame(forPointSize: CGSize(width: 400, height: 250), original: CGRect(x: 5, y: 5, width: 3, height: 3), screen: screen)
        #expect(tiny.size == CGSize(width: 400, height: 250))
    }
}
