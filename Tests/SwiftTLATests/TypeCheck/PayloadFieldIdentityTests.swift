import Foundation
import SwiftParser
import SwiftSyntax
import SwiftTLA
import Testing
import UpstreamParity
@testable import SwiftTLACompiler

extension ExecutableFieldIdentityTests {
    @Test("The declared scalar payload passes membership before enabledness, dispatch and checking")
    func payloadEnabledness() throws {
        typealias Counter = EnablednessCounter
        let first = try Counter.Machine.makeMachine()
        let registered: Counter.Action = .raise(to: 2)
        #expect(try first.enabledActions() == [registered])
        #expect(try first.formalCall(for: registered) == FormalActionCall(name: "Raise", arguments: [.int(2)]))
        let refusals: [(action: Counter.Action, reason: String)] = [
            (.raise(to: 1), "value == 0 && target > 1 does not hold"), (.raise(to: 3), "target is not one of its @In values")
        ]
        for (rejected, reason) in refusals {
            #expect(try first.isEnabled(rejected) == false)
            #expect(try first.successors(for: rejected).isEmpty)
            var trial = first
            #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: reason)) {
                try trial.step(rejected)
            }
            #expect(trial.snapshot == first.snapshot)
        }

        var arrival = first
        try arrival.step(registered)
        let accepted = arrival.snapshot
        #expect(arrival.state.value == 2)
        #expect(try first.isEnabled(registered))
        #expect(try first.successors(for: registered).map(\.snapshot) == [arrival.snapshot])
        #expect(try arrival.enabledActions() == [.next])
        try arrival.step(.next)
        #expect(arrival.state.value == 3)
        #expect(try arrival.enabledActions().isEmpty)

        var context = CheckingContext(registers: try first.initialCheckingRegisters())
        var actual: [Counter.Action: [Counter.Machine.Snapshot]] = [:]
        let found = try first.visitValidationOutcomes(checking: &context) { label, next in
            actual[label, default: []].append(next.snapshot)
            return true
        } onEvaluationFailure: { _, failure in throw failure }
        #expect(found)
        #expect(Set(actual.keys) == [registered])
        #expect(actual[registered] == [accepted])

        for selected in [true, false] {
            let scenario = CheckRequest<Counter.Machine>(
                selected ? "WithAvailable" : "WithoutAvailable", checking: selected ? [.Available] : [], deadlock: nil)
            let graph = try scenario.explore(maximumStates: 4)
            #expect(graph.states.map(\.state.value).sorted() == [0, 2, 3])
            #expect(graph.edgeCount == 2)
            #expect(graph.safetyViolations.isEmpty)
        }
    }

    @Test("Pinned TLC sees the same payload membership and transitions with and without the selected Available invariant",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredPayloadEnabledness() throws {
        let turn = try CheckedTurn(machine: EnablednessCounter.Machine.self, in: "StructEnablednessFixtures.swift")
        let exported = turn.bundle
        let raise = try turn.action("raise")
        let finish = try turn.action("next")
        #expect(raise == "Raise" && finish == "Finish")

        func n(_ value: Int) -> String { exported.usesConfiguredInt64 ? ConfiguredInt64.literal(value) : String(value) }

        let name = "FieldIdentityActionArgumentProbe"
        let probe = #"""
            ---- MODULE \#(name) ----
            EXTENDS \#(exported.root.name), TLC
            ExpectedSnapshot ==
                /\ value \in {\#(n(0)), \#(n(2)), \#(n(3))}
                /\ (ENABLED \#(raise)(\#(n(2)))) = (value = \#(n(0)))
                /\ ~(ENABLED \#(raise)(\#(n(1))))
                /\ (ENABLED \#(finish)) = (value = \#(n(2)))
            AllowedEdge ==
                \/ value = \#(n(0)) /\ value' = \#(n(2))
                \/ value = \#(n(2)) /\ value' = \#(n(3))
            ExpectedEdges == [][AllowedEdge]_value
            ExpectedTotal == TLCGet("stats").distinct = 3
            ====
            """#
        for selected in [true, false] {
            let keys: Set<String> = selected ? ["Available"] : []
            let request = CheckRequest<EnablednessCounter.Machine>("payload", checking: selected ? [.Available] : [], deadlock: nil)
            let rendered = try checkedScenario(request, in: "StructEnablednessFixtures.swift")
            #expect(rendered.invariantNames == keys)
            let bundle = rendered.tlaBundle
            #expect(bundle.cfg.contains("INVARIANT Available\n") == selected)
            let id = selected ? "field-identity-payload-available" : "field-identity-payload-unselected"
            let cfg = """
                INIT Init
                NEXT Next
                CHECK_DEADLOCK FALSE
                INVARIANT ExpectedSnapshot
                PROPERTY ExpectedEdges
                POSTCONDITION ExpectedTotal
                """ + rendered.invariantNames.map { "\nINVARIANT \($0)" }.joined()
            let result = try runProbe(bundle: bundle, root: bundle.root.tla, name: name, probe: probe, cfg: cfg, id: id)
            try #require(result.outcome == .completed, "\(result.output)")
            print("Semantic probe · \(id) · TLC=three states with only the admitted payload edge and Finish")
        }
    }
}
