@testable import SwiftTLA
import Testing

struct OwnedFrameTests {
    @Test func aProcedureKeepsItsArgumentAcrossAnOwnedTurn() throws {
        #expect(!OwnedFrameHolder._holdsTurnState)
        var machine = try OwnedFrameHolder.Machine.makeMachine()
        let start = try machine._systemModel()
        try machine.send(.acknowledge)
        let model = try machine._systemModel()
        #expect(model.accepted)
        #expect(model.reader.value == 9)
        #expect(model.reader.observed == 2)
        #expect(_ownedIdentity(start.reader) != _ownedIdentity(model.reader))
    }

    @Test func equalFieldsKeepDistinctSavedReadsUntilTheyResume() throws {
        func advance(_ machine: OwnedFrameHolder.Machine) throws -> OwnedFrameHolder.Machine {
            let moves = try machine.successors()
            try #require(moves.count == 1)
            return moves[0].machine
        }

        let start = try OwnedFrameHolder.Machine.makeMachine()
        var other = try start._systemModel()
        other.seedForFrameTest(3)
        let starts = [start, try start._systemStored(other)]
        let suspended = try starts.map { try advance(advance($0)) }
        for machine in suspended {
            let model = try machine._systemModel()
            #expect(!model.accepted)
            #expect(model.reader.value == 9)
            #expect(model.reader.observed == 0)
        }

        // Both readers are waiting at record(saved). Only the saved read differs.
        #expect(Set(suspended.map(\.snapshot)).count == 2)
        let resumed = try suspended.map { try advance($0)._systemModel().reader.observed }
        #expect(resumed == [2, 3])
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
