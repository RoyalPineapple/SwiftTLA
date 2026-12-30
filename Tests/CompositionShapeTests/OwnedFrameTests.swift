@testable import SwiftTLA
import Testing

struct FamilyCounterProjectionTests {
    @Test func anOwnedFamilyUsesTheCheckedLoopFieldAndPreservesBothCounters() throws {
        func reader(_ machine: _CheckedSubject<FamilyCounterHolder>) throws -> TLARecord {
            guard case .record(let state) = try machine.exportedRecord(),
                  case .record(let nested)? = state.value(named: "reader") else {
                throw ModelCompositionError.invalidProjection(model: "FamilyCounterHolder", field: "reader")
            }
            #expect(nested.value(named: "pc") == nil)
            #expect(nested.value(named: "process_round") == nil)
            #expect(nested.value(named: "position") == .function([.int(0): .string("add"), .int(1): .string("add")]))
            return nested
        }
        let start = try _CheckedSubject<FamilyCounterHolder>(configuredWith: .init())
        let initial = try reader(start)
        #expect(initial.value(named: "round") == .function([.int(0): .int(1), .int(1): .int(1)]))
        let moves = try start.successors()
        for id in 0...1 {
            let key = TLAValue.int(id)
            let other = TLAValue.int(1 - id)
            let totals = TLAValue.function([key: .int(1), other: .int(0)])
            let moved = try #require(try moves.first { try reader($0.machine).value(named: "totals") == totals })
            let actual = try reader(moved.machine)
            #expect(actual.value(named: "round") == .function([key: .int(2), other: .int(1)]))
        }
    }
}

struct OwnedFrameTests {
    @Test func aPassiveMemberAddsNoSitesBeforeTheSavedProcedure() throws {
        var model = try _CheckedSubject<StampedReader>(configuredWith: .init())._systemModel()
        let turns = model._turnList
        #expect(model.stamp._turnList.isEmpty)
        #expect(turns.map(\.number) == [1, 2, 3])
        #expect(turns.map { StampedReader._linkedName($0) } == ["reader_sample", "reader_write", "reader_record"])
        for turn in turns {
            let ran = try model._take(turn, includeStutters: true)
            try #require(ran)
            #expect(model.stamp.version == 7)
        }
        #expect(model.reader.value == 9)
        #expect(model.reader.observed == 2)
        #expect(model._finished)
    }

    @Test func procedureActionsUseTheCompiledCaseAndKeepTheExportedLabel() {
        let turns = OwnedFrameReader()._turnList
        #expect(turns.compactMap { OwnedFrameReader._ownedAction($0) } == [.sample, .procedure_replace_write, .record])
        #expect(turns.map { OwnedFrameReader._linkedName($0) } == ["sample", "write", "record"])
    }

    // Both exported holders allow acknowledge at every reader position. It changes only accepted.
    private func readerStep<Spec: SystemSpecification>(
        _ name: String, from source: SystemSnapshot<Spec>, alongside input: Spec.Action
    ) throws -> SystemSnapshot<Spec> {
        #expect(try source.actionCandidates().contains(input))
        #expect(try source.isEnabled(input))
        let moves = try source.successors()
        let calls = try moves.map { try source.formalCall(for: $0.action) }
        try #require(calls == [FormalActionCall(name: "acknowledge"), FormalActionCall(name: name)])
        #expect(moves[0].action == input)
        guard case .record(let before) = try source.exportedRecord(),
              case .record(let advanced) = try moves[1].machine.exportedRecord() else {
            throw ModelCompositionError.invalidProjection(model: Spec.name, field: "reader")
        }
        #expect(before.value(named: "accepted") == .bool(false))
        #expect(try moves[0].machine.exportedRecord() == .record(before.replacing(.bool(true), for: "accepted")))
        #expect(advanced.value(named: "accepted") == .bool(false))
        return moves[1].machine
    }

    @Test func embeddedOwnFieldsUseTheExportedNamesAndSavedValue() throws {
        var machine = try _CheckedSubject<EmbeddedFrameHolder>(configuredWith: .init())
        func check(_ state: _CheckedSubject<EmbeddedFrameHolder>, position: String, saved: TLAValue) throws {
            guard case .record(let root) = try state.exportedRecord(),
                  case .record(let reader)? = root.value(named: "reader"),
                  case .record(let marker)? = reader.value(named: "marker") else {
                Issue.record("Missing reader or marker")
                return
            }
            #expect(reader.value(named: "pc") == nil)
            #expect(reader.value(named: "process_saved") == nil)
            #expect(reader.value(named: "position") == .string(position))
            #expect(reader.value(named: "saved") == saved)
            #expect(marker.value(named: "marked") == .bool(false))
        }
        try check(machine, position: "sample", saved: .constant("None"))
        machine = try readerStep("reader_sample", from: machine, alongside: .acknowledge)
        try check(machine, position: "record", saved: .int(2))
        machine = try readerStep("reader_record", from: machine, alongside: .acknowledge)
        let finished = try machine._systemModel()
        #expect(finished.reader.observed == 2)
        #expect(!finished.accepted)
        let inputs = try machine.successors()
        try #require(inputs.map(\.action) == [.acknowledge])
        let acknowledged = try inputs[0].machine._systemModel()
        #expect(acknowledged.accepted)
        #expect(acknowledged.reader.observed == 2)
    }

    @Test func aProcedureKeepsItsArgumentAcrossAnOwnedTurn() throws {
        var machine = try _CheckedSubject<OwnedFrameHolder>(configuredWith: .init())
        let start = try machine._systemModel()
        try machine.send(.acknowledge)
        let model = try machine._systemModel()
        #expect(model.accepted)
        #expect(model.reader.value == 9)
        #expect(model.reader.observed == 2)
        #expect(_ownedIdentity(start.reader) != _ownedIdentity(model.reader))
    }

    @Test func equalFieldsKeepDistinctSavedReadsUntilTheyResume() throws {
        let start = try _CheckedSubject<OwnedFrameHolder>(configuredWith: .init())
        var other = try start._systemModel()
        other.seedForFrameTest(3)
        let starts = [start, try start._systemStored(other)]
        let suspended = try starts.map { machine in
            let sampled = try readerStep("reader_sample", from: machine, alongside: .acknowledge)
            return try readerStep("reader_write", from: sampled, alongside: .acknowledge)
        }
        for machine in suspended {
            let model = try machine._systemModel()
            #expect(!model.accepted)
            #expect(model.reader.value == 9)
            #expect(model.reader.observed == 0)
        }

        // Both readers are waiting at record(saved). Only the saved read differs.
        #expect(Set(suspended.map(\.snapshot)).count == 2)
        let resumed = try suspended.map {
            try readerStep("reader_record", from: $0, alongside: .acknowledge)._systemModel().reader.observed
        }
        #expect(resumed == [2, 3])
    }

    @Test func aSuspendedReadIsPartOfTheOwnedValue() throws {
        func suspend(_ seed: Int) throws -> OwnedFrameHolder {
            var root = OwnedFrameHolder()
            root.seedForFrameTest(seed)
            let turns = root._turnList
            try #require(turns.count == 3)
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
        let reads = try [left, right].map { try _heldFormal(OwnedFrameReader.self, $0.reader) }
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
            try _heldFormal(OwnedFrameCounter.self, reader)
        }
        let start = try projection(reader)
        #expect(start.value(for: stack) == .tuple([]))
        let entered = try OwnedFrameCounter._heldTake(1, on: &reader, choices: nil, assertions: nil)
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
        let wrote = try OwnedFrameCounter._heldTake(2, on: &reader, choices: nil, assertions: nil)
        try #require(wrote == true)
        #expect(reader.recorded == 8)
        #expect(try projection(reader).value(for: stack) == .tuple([]))
        let recorded = try OwnedFrameCounter._heldTake(3, on: &reader, choices: nil, assertions: nil)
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
