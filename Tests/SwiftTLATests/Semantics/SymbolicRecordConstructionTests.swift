import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
@testable import SwiftTLAModelExpansion

struct SymbolicRecordConstructionTests {
    @Test("Action arguments construct and update ordinary Swift record fields")
    func executesRecordActionArguments() throws {
        for input in [1, 2] {
            let argument = RecordActionParameterModel.Packet(count: input, ready: false)
            var constructed = try RecordActionParameterModel.Machine.makeMachine()
            try constructed.send(.construct(input: argument))
            #expect(constructed.state.packet.count == input && !constructed.state.packet.ready)
            #expect(try constructed.formalCall(for: .construct(input: argument)).arguments ==
                [.record(["count": .int(input), "ready": .bool(false)])])

            var updated = try RecordActionParameterModel.Machine.makeMachine()
            try updated.send(.update(input: argument))
            #expect(updated.state.packet.count == input && !updated.state.packet.ready)
            #expect(try updated.formalCall(for: .update(input: argument)).arguments ==
                [.record(["count": .int(input), "ready": .bool(false)])])
        }

        let initials = try RecordActionParameterModel.Machine.initialMachines()
        #expect(initials.count == 1)
        let machine = try #require(initials.first)
        #expect(machine.state.packet.count == 0 && !machine.state.packet.ready)
        #expect(throws: GeneratedMachineError.invalidInitialState) {
            try RecordActionParameterModel.Machine.makeMachine(.init(packet: .init(count: 3, ready: false)))
        }
        let first = RecordActionParameterModel.Action.construct(input: .init(count: 1, ready: false))
        let same = RecordActionParameterModel.Action.construct(input: .init(count: 1, ready: false))
        let second = RecordActionParameterModel.Action.construct(input: .init(count: 2, ready: false))
        let update = RecordActionParameterModel.Action.update(input: .init(count: 1, ready: false))
        let firstCall = try machine.formalCall(for: first)
        let secondCall = try machine.formalCall(for: second)
        let updateCall = try machine.formalCall(for: update)
        #expect(firstCall.arguments == [.record(["count": .int(1), "ready": .bool(false)])])
        #expect(secondCall.arguments == [.record(["count": .int(2), "ready": .bool(false)])])
        #expect(firstCall.name == secondCall.name && firstCall.name != updateCall.name)
        #expect(first == same)
        #expect(first != second)
        #expect(first != update)
        #expect(Set([first, same, second, update]).count == 3)
        var cachedCalls: [RecordActionParameterModel.Action: FormalActionCall] = [:]
        cachedCalls[first] = firstCall
        cachedCalls[second] = secondCall
        cachedCalls[update] = updateCall
        #expect(cachedCalls.count == 3)
        #expect(cachedCalls[first] == firstCall)
        #expect(cachedCalls[second] == secondCall)
        #expect(cachedCalls[update] == updateCall)

        let expectedCalls = Set(["construct", "update"].flatMap { name in
            [1, 2].map { count in
                FormalActionCall(name: name, arguments: [.record(["count": .int(count), "ready": .bool(false)])])
            }
        })
        let candidates = try machine.actionCandidates()
        #expect(candidates.count == 6)
        #expect(Set(try candidates.map { try machine.formalCall(for: $0) }) == expectedCalls.union([
            .init(name: "conflicting"), .init(name: "matching")
        ]))
        let successors = try machine.successors()
        #expect(successors.count == 5)
        #expect(successors.map { $0.machine.state.packet.count }.sorted() == [1, 1, 1, 2, 2])
        #expect(try machine.successors(for: .matching).map { $0.state.packet.count } == [1])
        let graph = try ReachabilityGraph(initialMachines: [machine], maximumStates: 10)
        #expect(graph.transitions.keys.map { $0.state.packet.count }.sorted() == [0, 1, 2])
        #expect(graph.safetyViolations.isEmpty)
        for edges in graph.transitions.values {
            #expect(edges.count == 5)
            #expect(Set(try edges.map { try machine.formalCall(for: $0.action) }) == expectedCalls.union([
                .init(name: "matching")
            ]))
            for edge in edges {
                if edge.action == .matching {
                    #expect(edge.target.state.packet.count == 1)
                } else {
                    #expect(try machine.formalCall(for: edge.action).arguments ==
                        [.record(["count": .int(edge.target.state.packet.count), "ready": .bool(false)])])
                }
                #expect(!edge.target.state.packet.ready)
            }
        }

        for action in [
            RecordActionParameterModel.Action.construct(input: .init(count: 3, ready: false)),
            .update(input: .init(count: 3, ready: false)),
            .conflicting
        ] {
            var selected = machine
            let before = selected.snapshot
            #expect(try !selected.isEnabled(action))
            #expect(try selected.successors(for: action).isEmpty)
            #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try selected.send(action) }
            #expect(selected.snapshot == before)
        }
    }

    @Test("Nested record argument domains govern both enumeration and dispatch")
    func dispatchesBoundedSequenceRecords() throws {
        let two = BoundedPacketActionModel.Action.write(packet: .init(elements: [.first, .second]))
        var narrow = try BoundedPacketActionModel.Machine.makeMachine(configuration: .init(limit: 1))
        let before = narrow.snapshot
        #expect(try !narrow.actionCandidates().contains(two))
        #expect(try narrow.successors(for: two).isEmpty)
        #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try narrow.send(two) }
        #expect(narrow.snapshot == before)

        var wide = try BoundedPacketActionModel.Machine.makeMachine(configuration: .init(limit: 2))
        #expect(try wide.actionCandidates().contains(two))
        try wide.send(two)
        #expect(wide.state.size == 2)
        try wide.send(.reset)
        #expect(wide.state.size == 0)
    }

    @Test("Symbolic record constructors preserve nested Swift values and parameter bindings")
    func executesTypedRecords() throws {
        let scenario = try #require(try SymbolicRecordConstructionModel.Machine.validationScenarios().first)
        var machine = try #require(try scenario.initialMachines().first)
        #expect(machine.state.packet.payload.value == 2 && !machine.state.packet.ready)
        try machine.send(.advance)
        #expect(machine.state.packet.payload.value == 3 && machine.state.packet.ready)
        try machine.send(.advance)
        #expect(machine.state.packet.payload.value == 4 && machine.state.packet.ready)
        #expect(try !machine.isEnabled(.advance))
        let graph = try scenario.explore(maximumStates: 10)
        #expect(graph.transitions.count == 3)
        let bundle = try compiledFixture(SymbolicRecordConstructionModel.self, in: "SymbolicRecordConstructionFixtures.swift").render(validation: scenario).tlaBundle
        #expect(bundle.tla.contains("payload |->"))
        #expect(bundle.tla.contains("ready |->"))
    }

    @Test("Symbolic construction keeps typed expressions until the formal boundary")
    func retainsSourceExpressions() {
        let value = SymbolicRecordConstructionModel.Payload.expression(value: Expr<Int>(.variable("count")))
        let packet: Expr<SymbolicRecordConstructionModel.Packet> =
            SymbolicRecordConstructionModel.Packet.expression(payload: value, ready: true)
        #expect(packet.stateExpr == .recordLiteral(.init(orderedFields: [
            .init(name: "payload", value: .recordLiteral(.init(orderedFields: [
                .init(name: "value", value: .variable("count"))
            ]))),
            .init(name: "ready", value: .bool(true))
        ])))
    }

    @Test("Symbolic constructors retain the same resolved nominal type as concrete constructors")
    func preservesNominalIdentity() throws {
        let model = try swiftRecordModel(replacement: "Packet.expression(count: saved.count + 1, ready: true)")
        let variable = try #require(model.program.layout.variables.first { $0.declaration.name == "packet" })
        #expect(model.program.variableTypes[variable.id] == .nominalRecord("RecordMachine.Packet", [
            .init(name: "count", type: .int), .init(name: "ready", type: .bool)
        ]))
    }

    @Test("Symbolic constructors reject invalid identities, fields, and value types", arguments: [
        "Other.expression(count: 1, ready: true)",
        "Packet.expression(count: true, ready: true)",
        "Packet.expression(count: 1)",
        "Packet.expression(count: 1, ready: true, extra: 2)",
        "Packet.expression(count: 1, count: 2, ready: true)"
    ])
    func rejectsInvalidConstruction(_ replacement: String) throws {
        #expect(throws: CompilationDiagnostic.self) { try swiftRecordModel(replacement: replacement) }
    }
}
