import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
@testable import UpstreamParity

struct RecordUnionOrderingTests {
    @Test("structural duplicates keep their first representative in encounter order")
    func firstEquivalentMemberWins() {
        let members = ["b1", "a1", "b2", "a2", "c1"]
        #expect(_NativeMachineOperations.distinctMembers(members, orderedBy: { $0.prefix(1) < $1.prefix(1) })
            == ["b1", "a1", "c1"])
    }

    @Test("guarded record union views support symbolic updates and sentinel transitions")
    func updatesSentinelUnion() throws {
        typealias Model = RecordUnionSentinelModel
        var machine = try #require(Model.Machine.initialMachines().first { $0.state.value == .second(.noBlock) })
        #expect(try machine.enabledActions() == [.create])
        try machine.send(.create)
        for balance in 1...3 {
            try machine.send(.advance)
            #expect(machine.state.value == .first(.init(
                block: .init(account: "NoBlock", balance: balance), signature: "NoBlock")))
        }
        #expect(try machine.enabledActions() == [.clear])
        try machine.send(.clear)
        #expect(machine.state.value == .second(.noBlock))
        let graph = try ReachabilityGraph(initialMachines: Model.Machine.initialMachines(), maximumStates: 100)
        #expect(graph.transitions.count == 6)
        #expect(graph.transitions.values.reduce(0) { $0 + $1.count } == 9)
    }

    @Test("model-value sentinel unions preserve native identity and reject string substitutes")
    func preservesSentinelIdentity() throws {
        typealias Model = RecordUnionSentinelModel
        let machines = try Model.Machine.initialMachines()
        let values = machines.map(\.state.value)
        #expect(values.count == 3)
        let valueToken = try #require(TLAStateProjection.Token(validating: "value"))
        let projectedValues = try machines.map { machine in
            try #require(try machine.formalProjection(of: machine.snapshot).value(for: valueToken))
        }
        let formal = projectedValues.map { CompiledValue(formal: $0) }
        #expect(formal == formal.sorted())
        #expect(values.last == .second(.noBlock))
        #expect(Set(formal).count == 3)
        for value in projectedValues {
            let decoded = try #require(Model.Value(formalValue: value))
            #expect(decoded.tlaValue == value)
        }
        #expect(Model.Value(formalValue: .constant("NoBlock")) == .second(.noBlock))
        #expect(Model.Value(formalValue: .string("NoBlock")) == nil)
        #expect(Model.Value(formalValue: .constant("UnknownBlock")) == nil)
        #expect(Model.Value(formalValue: .record(["type": .string("none")])) == nil)
        #expect(Model.Value(formalValue: .record([
            "block": .record(["account": .string("account"), "balance": .int(3), "extra": .bool(true)]),
            "signature": .string("signature")
        ])) == nil)
    }

    @Test("mixed record domains render as equivalent initial alternatives")
    func rendersMixedRecordDomainWithoutTLCSetOrdering() throws {
        let tla = try compiledFixture(RecordUnionFieldDomainModel.self, in: "../../Sources/UpstreamParity/ValidationModels/RecordUnionValues.swift").render().tlaBundle.tla
        #expect(tla.contains("value = [value |-> -1]"))
        #expect(tla.contains("value = [value |-> 0]"))
        #expect(tla.contains("value = [value |-> FALSE]"))
        #expect(tla.contains("value = [value |-> TRUE]"))
        #expect(tla.contains("value \\in {[value |->") == false)
    }

    @Test("same-field record unions retain disjoint value types and native ordering")
    func preservesFieldDomains() throws {
        let values = try RecordUnionFieldDomainModel.Machine.initialMachines().map { $0.state.value }
        #expect(values == [.first(.init(value: -1)), .first(.init(value: 0)),
                           .second(.init(value: false)), .second(.init(value: true))])
        for value in values {
            #expect(RecordUnionFieldDomainModel.Value(formalValue: value.tlaValue) == value)
        }
        #expect(RecordUnionFieldDomainModel.Value(formalValue: .record(["value": .string("0")])) == nil)
    }

    @Test("nested record unions use complete structural order in generated native initialization")
    func preservesStructuralOrder() throws {
        let machines = try RecordUnionOrderingModel.Machine.initialMachines()
        let values = machines.map { $0.state.value }
        #expect(values.count == 6)
        let formal = values.map { CompiledValue(formal: $0.tlaValue) }
        #expect(formal == formal.sorted())
        #expect(Set(formal).count == 6)
        #expect(values[0] == .first(.init(a: 0, z: 2)))
        #expect(values[1] == .second(.first(.init(a: 1, b: 9))))
        #expect(values[2] == .second(.first(.init(a: 2, b: -1))))
        #expect(values[3] == .first(.init(a: 2, z: 0)))
        #expect(values[4] == .second(.second(.init(a: [], c: false))))
        #expect(values[5] == .second(.second(.init(a: [1], c: true))))
        for var machine in machines {
            let before = machine.state.value
            #expect(RecordUnionOrderingModel.Value(formalValue: before.tlaValue) == before)
            try machine.send(.finish)
            #expect(machine.state.value == before)
        }
    }

    @Test("record union boundaries reject unknown and malformed record shapes")
    func rejectsMalformedRecords() {
        typealias Value = RecordUnionOrderingModel.Value
        #expect(Value(formalValue: .record(["a": .int(1)])) == nil)
        #expect(Value(formalValue: .record(["a": .int(1), "z": .int(2), "b": .int(3)])) == nil)
        #expect(Value(formalValue: .record(["a": .bool(true), "z": .int(2)])) == nil)
        #expect(Value(formalValue: .record(["a": .tuple([]), "c": .int(1)])) == nil)
    }

    @Test("five signed-block record shapes and model-value sentinel retain exact values")
    func preservesSignedBlockAlternatives() throws {
        typealias Model = SignedBlockAlternativesModel
        let machines = try Model.Machine.initialMachines()
        let values = machines.map(\.state.value)
        #expect(values.count == 6)
        #expect(Set(values).count == 6)
        let graph = try ReachabilityGraph(initialMachines: machines, maximumStates: 12)
        #expect(graph.initialStates.count == 6)
        #expect(graph.transitions.count == 12)
        #expect(graph.safetyViolations.isEmpty && graph.deadlockedStates.isEmpty)
        let valueToken = try #require(TLAStateProjection.Token(validating: "value"))
        let projectedValues = try machines.map { machine in
            try #require(try machine.formalProjection(of: machine.snapshot).value(for: valueToken))
        }
        let formal = projectedValues.map { CompiledValue(formal: $0) }
        #expect(formal == formal.sorted())
        for var machine in machines {
            let before = machine.state.value
            let projected = try #require(try machine.formalProjection(of: machine.snapshot).value(for: valueToken))
            let decoded = try #require(Model.Value(formalValue: projected))
            #expect(decoded.tlaValue == projected)
            #expect(machine.state.ledger == ["hash": .second(.value)])
            #expect(machine.state.pending == [.second(.value)])
            try machine.send(.finish)
            #expect(machine.state.value == before)
        }
        #expect(Model.Value(formalValue: .record(["block": .record(["type": .string("genesis")])])) == nil)
    }
}
