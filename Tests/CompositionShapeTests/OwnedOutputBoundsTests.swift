@testable import SwiftTLA
import Testing

struct OwnedOutputBoundsTests {
    @Test func aLaterTurnFitsInAPartiallyOccupiedMailbox() throws {
        var driver = SearchDriver()
        let start = SearchDriver.Machine.Action.start
        #expect(SearchDriver._sends(start).sendsNothing)
        let started = driver._apply(start)
        #expect(started)
        var turns: [SearchDriver._Turn] = []
        driver._turns { turns.append($0) }
        let turn = try #require(turns.first { SearchDriver._sends($0)[0] > 0 })
        let sends = SearchDriver._sends(turn)[0]
        #expect(sends == 1)
        #expect(linkAdmits(before: 1, after: 1 + sends, capacity: 2))
        let restarted = driver._take(turn)
        #expect(restarted)
        #expect(driver._said.isEmpty)
        let finished = driver._take(turn)
        #expect(finished)
        #expect(driver._said.count == 1)
    }
}
