@testable import SwiftTLA
import Testing

struct OwnedFrameTests {
    @Test func aProcedureKeepsItsArgumentAcrossAnOwnedTurn() throws {
        var machine = try OwnedFrameHolder.Machine.makeMachine()
        try machine.send(.acknowledge)
        let model = try machine._systemModel()
        #expect(model.accepted)
        #expect(model.reader.value == 9)
        #expect(model.reader.observed == 2)
    }

    @Test func aCopyDeliversItsOutputOnceWithItsOwnID() throws {
        var model = T_OC_PNN()
        let first = MemberID<M_PNN>()
        let second = MemberID<M_PNN>()
        let addedSecond = model._apply(.add(id: second))
        try #require(addedSecond)
        let addedFirst = model._apply(.add(id: first))
        try #require(addedFirst)
        let turns = model._turnList
        try #require(turns.count == 2)
        let finishedSecond = model._take(turns[1])
        try #require(finishedSecond)
        #expect(model.heard == [second])
        #expect(model._said == [.heard])
        model._said = []
        let repeated = model._take(turns[1])
        #expect(!repeated)
        #expect(model._said.isEmpty)
        let finishedFirst = model._take(turns[0])
        try #require(finishedFirst)
        #expect(model.heard == [first, second])
        #expect(model._said == [.heard])
    }
}
