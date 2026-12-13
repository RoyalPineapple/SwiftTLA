@testable import SortVisualizer
import XCTest

final class SortPlaybackTests: XCTestCase {
    @MainActor
    func testCancelledPlaybackCannotClearItsReplacement() async throws {
        let (ticks, continuation) = AsyncStream<Void>.makeStream()
        defer { continuation.finish() }
        let session = SortSession { _ in
            var iterator = ticks.makeAsyncIterator()
            _ = await iterator.next()
        }
        defer { session.pause() }

        let oldRun = try XCTUnwrap(session.play())
        session.reset()
        let replacement = try XCTUnwrap(session.play())
        await oldRun.value
        XCTAssertTrue(session.playing)
        XCTAssertFalse(replacement.isCancelled)

        session.pause()
        await replacement.value
        XCTAssertFalse(session.playing)
    }
}
