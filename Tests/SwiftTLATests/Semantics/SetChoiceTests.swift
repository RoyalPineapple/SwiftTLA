import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct SetChoiceTests {
    @Test("Formal selection picks the member that passes the test and fails on an empty set")
    func selectsFromOrdinarySet() throws {
        let values = StateExpr.setLiteral([.int(3), .int(1), .int(2)])
        let minimum = StateExpr.choose(values, "candidate",
            .forAll(values, "other", .lessOrEqual(.variable("candidate"), .variable("other"))))
        #expect(try evaluateClosed(minimum) == .int(1))
        let empty = StateExpr.choose(.setLiteral([]), "candidate", .bool(true))
        #expect(throws: EvalError.noSatisfyingChoice) { try evaluateClosed(empty) }
    }

    @Test("configured Swift sets retain nondeterministic choices under one action label")
    func completeGraphs() throws {
        for scenario in try SetChoiceScenarios.all() {
            let members = scenario.configuration.members
            let graph = try scenario.explore(maximumStates: 10)
            #expect(graph.initialStates.count == 1)
            #expect(graph.transitions.count == members.count + 1)
            let edgeCount: Int = graph.transitions.values.reduce(0) { $0 + $1.count }
            let expectedEdgeCount: Int = (members.count + 1) * members.count
            #expect(edgeCount == expectedEdgeCount)
            #expect(graph.deadlockedStates.count == (members.isEmpty ? 1 : 0))
            for edges in graph.transitions.values {
                #expect(Set(edges.map { $0.target.state.selected }) == members)
                #expect(edges.allSatisfy { $0.action == .pick })
            }
            var machine = try #require(scenario.initialMachines().first)
            let before = machine.snapshot
            if members.count == 1 {
                try machine.send(.pick)
                #expect(machine.state.selected == 1)
            } else {
                #expect(throws: GeneratedMachineError.self) { try machine.send(.pick) }
                #expect(machine.snapshot == before)
            }
            let rendered = try compiledFixture(SetChoiceMachine.self, in: "SetChoiceFixtures.swift").render(validation: scenario)
            #expect(rendered.tlaBundle.tla.contains("\\in members"))
            #expect(!rendered.tlaBundle.tla.contains("VARIABLES pc"))
        }
    }
}
