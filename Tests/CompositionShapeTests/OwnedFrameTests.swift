@testable import SwiftTLA
import Testing

struct OwnedFrameTests {
    @Test func procedureActionsUseTheCompiledCaseAndKeepTheExportedLabel() {
        let turns = OwnedFrameReader()._turnList
        #expect(turns.compactMap { OwnedFrameReader._ownedAction($0) } == [.sample, .procedure_replace_write, .record])
        #expect(turns.map { OwnedFrameReader._linkedName($0) } == ["sample", "write", "record"])
    }

    @Test func aProcedureKeepsItsArgumentAcrossAnOwnedTurn() throws {
        #expect(OwnedFrameHolder._holdsTurnState)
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

    @Test func aSuspendedReadIsPartOfTheOwnedValue() throws {
        func suspend(_ seed: Int) throws -> OwnedFrameHolder {
            var root = OwnedFrameHolder()
            root.seedForFrameTest(seed)
            let turns = root._turnList
            try #require(turns.count == 3)
            for turn in turns { #expect(OwnedFrameHolder._holdsActions(turn)) }
            let early = root._take(turns[1])
            #expect(!early)
            for turn in turns.prefix(2) {
                let taken = root._take(turn)
                try #require(taken)
            }
            return root
        }

        var left = try suspend(2)
        var right = try suspend(3)
        #expect(left.reader.value == right.reader.value)
        #expect(left.reader.observed == right.reader.observed)
        #expect(left.reader.position == right.reader.position)
        #expect(Set([left.reader.structuralIdentity, right.reader.structuralIdentity]).count == 2)
        #expect(Set([left.structuralIdentity, right.structuralIdentity]).count == 2)
        let reads = try [left, right].map { try _heldFormal(OwnedFrameReader.Machine.self, $0.reader) }
        #expect(reads[0] != reads[1])

        // Resuming one copy cannot write the saved local or position of the other.
        let resume = try #require(left._turnList.last)
        let advanced = right._take(resume)
        try #require(advanced)
        #expect(right.reader.observed == 3)
        #expect(left.reader.observed == 0)
        let continued = left._take(resume)
        try #require(continued)
        #expect(left.reader.observed == 2)
        let repeated = left._take(resume)
        #expect(!repeated)
    }

    @Test func aProcedurePublishesItsStackAndRestoresItsCaller() throws {
        var reader = OwnedFrameCounter()
        let stack = try #require(TLAStateProjection.Token(validating: "stack"))
        func projection(_ reader: OwnedFrameCounter) throws -> TLAStateProjection {
            try _heldFormal(OwnedFrameCounter.Machine.self, reader)
        }
        let start = try projection(reader)
        #expect(start.value(for: stack) == .tuple([]))
        let entered = try OwnedFrameCounter.Machine._authoredTurn(1, on: &reader)
        try #require(entered == true)
        let waiting = try projection(reader)
        guard case .tuple(let frames)? = waiting.value(for: stack) else {
            Issue.record("Missing procedure stack")
            return
        }
        #expect(frames.count == 1)
        var lostStack = reader
        lostStack._swiftTLAStack.removeAll()
        #expect(lostStack.structuralIdentity != reader.structuralIdentity)
        var lostSlot = reader
        lostSlot._swiftTLAArgument0 = 0
        #expect(lostSlot.structuralIdentity != reader.structuralIdentity)
        let refused = reader._apply(.setOffset(offset: 3))
        #expect(!refused)
        #expect(try projection(reader) == waiting)
        let applied = reader._apply(.setOffset(offset: 1))
        try #require(applied)
        #expect(try projection(reader).value(for: stack) == waiting.value(for: stack))
        let wrote = try OwnedFrameCounter.Machine._authoredTurn(2, on: &reader)
        try #require(wrote == true)
        #expect(reader.recorded == 8)
        #expect(try projection(reader).value(for: stack) == .tuple([]))
        let recorded = try OwnedFrameCounter.Machine._authoredTurn(3, on: &reader)
        try #require(recorded == true)
        #expect(reader.recorded == 9)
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
