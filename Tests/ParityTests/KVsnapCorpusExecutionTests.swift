@testable import UpstreamPorts
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
import UpstreamParity

struct KVsnapCorpusExecutionTests {
    @Test("operation records retain typed transaction and missing-value alternatives")
    func preservesOperationValueTypes() {
        typealias Operation = KVsnapModel.Operation
        let values: [KVsnapModel.Value] = [.transaction(.t1), .transaction(.t2), .transaction(.t3), .noValue]
        let records = values.map { Operation(op: .write, key: .k2, value: $0) }
        #expect(Set(records).count == values.count)
        for record in records {
            #expect(Operation(formalValue: record.tlaValue) == record)
        }
        #expect(Operation(formalValue: .record(["op": .string("write"), "key": .constant("k2"), "value": .constant("foreign")])) == nil)
        #expect(Operation(formalValue: .record(["op": .string("write"), "key": .constant("k2")])) == nil)
    }

    @Test("Snapshot-isolation generated initialization and transaction choices remain typed")
    func nativeSnapshotIsolationRelation() throws {
        var native = try KVsnapModel.Machine.makeMachine()
        let projection = try native.formalProjection(of: native.snapshot)
        #expect(Set(projection.entries.map { $0.token.description }) == [
            "pc", "store", "tx", "missed", "snapshotStore", "read_keys", "write_keys", "ops"
        ])
        #expect(native.state.tx.isEmpty)
        #expect(Set(native.state.store.keys) == [.k1, .k2])
        #expect(native.state.store.values.allSatisfy { $0 == .noValue })
        #expect(native.state.missed.values.allSatisfy { $0.isEmpty })
        #expect(try native.violatedInvariants(atLevel: 1).isEmpty)
        #expect(try Set(native.enabledActions()) == [
            .start(process: .t1), .start(process: .t2), .start(process: .t3)
        ])
        let nativeAlternatives = try native.successors().filter { $0.action == .start(process: .t1) }
        #expect(nativeAlternatives.count == 9)
        #expect(Set(nativeAlternatives.map { $0.machine.snapshot }).count == 9)
        #expect(nativeAlternatives.allSatisfy {
            $0.machine.state.tx == [.t1] && $0.machine.state.store == native.state.store
                && $0.machine.state.missed == native.state.missed
        })
        let before = native.state
        do {
            try native._step(.start(process: .t1))
            Issue.record("Distinct read/write key choices must remain ambiguous")
        } catch GeneratedMachineError.ambiguousAction {}
        #expect(native.state == before)
        var nativeFrontier = nativeAlternatives.map(\.machine)
        let stages: [KVsnapModel.Machine.Action] = [
            .read(process: .t1), .update(process: .t1), .commit(process: .t1)
        ]
        for action in stages {
            nativeFrontier = try nativeFrontier.flatMap { machine in
                try machine.successors().filter { $0.action == action }.map(\.machine)
            }
            #expect(!nativeFrontier.isEmpty)
            #expect(try nativeFrontier.allSatisfy { try $0.violatedInvariants(atLevel: 1).isEmpty })
            if action == .commit(process: .t1) {
                #expect(nativeFrontier.allSatisfy { $0.state.tx.isEmpty })
                #expect(nativeFrontier.allSatisfy {
                    $0.state.store.values.contains(.transaction(.t1))
                        && $0.state.store.values.allSatisfy { $0 == .transaction(.t1) || $0 == .noValue }
                })
            } else {
                #expect(nativeFrontier.allSatisfy {
                    $0.state.tx == [.t1] && $0.state.store == native.state.store
                })
            }
        }
    }

    @Test("a conflicting commit finishes without publishing the transaction’s snapshot")
    func conflictingCommitFinishesWithoutWrites() throws {
        typealias Model = KVsnapModel
        let writeKeys = try #require(TLAStateProjection.Token(validating: "write_keys"))
        let pc = try #require(TLAStateProjection.Token(validating: "pc"))
        enum StartError: Error { case noWriterOfFirstKey(Model.Transaction) }
        func start(_ transaction: Model.Transaction, from machine: Model.Machine) throws -> Model.Machine {
            let starts = try machine.successors().filter { $0.action == .start(process: transaction) }
            let selected = try starts.first { successor in
                let projection = try successor.machine.formalProjection(of: successor.machine.snapshot)
                guard case .function(let keys) = projection.value(for: writeKeys) else { return false }
                return keys[transaction.tlaValue] == .set([.constant("k1")])
            }
            guard let selected else { throw StartError.noWriterOfFirstKey(transaction) }
            return selected.machine
        }

        var machine = try start(.t1, from: Model.Machine.makeMachine())
        machine = try start(.t2, from: machine)
        for transaction in [Model.Transaction.t1, .t2] {
            try machine.step(.read(process: transaction))
            try machine.step(.update(process: transaction))
        }
        try machine.step(.commit(process: .t1))
        #expect(machine.state.store[.k1] == .transaction(.t1))
        #expect(machine.state.missed[.t2] == [.k1])
        let beforeConflict = machine.state
        try machine.step(.commit(process: .t2))
        #expect(machine.state == beforeConflict)
        let completed = try machine.formalProjection(of: machine.snapshot)
        guard case .function(let positions) = completed.value(for: pc) else {
            Issue.record("The complete snapshot must retain the transaction positions.")
            return
        }
        #expect(positions[.constant("t2")] == .string("Done"))
    }
}
