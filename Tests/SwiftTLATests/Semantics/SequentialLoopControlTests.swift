import Foundation
import SwiftTLA
import Testing
@testable import SwiftTLACompiler

struct SequentialLoopControlTests {

    @Test("a blocked endless loop remains a deadlock without synthetic termination")
    func preservesDeadlock() throws {
        let graph = try ReachabilityGraph(initialMachines: GuardedEndlessLoop.Machine.initialMachines(), maximumStates: 4)
        #expect(graph.transitions.count == 2)
        #expect(graph.deadlockedStates.map { $0.state.value } == [1])
        let turn = try CheckedTurn(machine: GuardedEndlessLoop.Machine.self, in: "SequentialLoopControlFixtures.swift")
        // The shared process representation carries a position. No transition can reach finished.
        let advance = try turn.definition(turn.action("advance"))
        #expect(try turn.definition("Init").contains(#"position = "advance""#))
        #expect(advance.contains(#"position = "advance""#))
        #expect(advance.contains("value < 1"))
        #expect(advance.contains(#"position' = "advance""#))
        #expect(!advance.contains("finished"))
        #expect(try turn.definition(turn.action("Terminating")).contains(#"position = "finished""#))
    }

    @Test("a conditional loop retains control state and normal completion")
    func preservesCompletion() throws {
        let graph = try ReachabilityGraph(initialMachines: FinishingLoop.Machine.initialMachines(), maximumStates: 4)
        #expect(graph.transitions.count == 3)
        #expect(graph.deadlockedStates.isEmpty)
        let initial = try #require(graph.initialStates.first)
        let body = try #require(graph.transitions[initial]?.first)
        #expect(body.action == .advance)
        #expect(body.target.state.value == 1)
        let exit = try #require(graph.transitions[body.target]?.first)
        #expect(exit.action == .advance)
        #expect(exit.target.state.value == body.target.state.value)
        let terminal = try #require(graph.transitions[exit.target]?.first)
        #expect(terminal.action == .Terminating)
        #expect(terminal.target == exit.target)
    }

    @Test("A disabled loop step retains only failures reached before its guard")
    func retainsOverflowBeforeDisabledGuard() throws {
        let assignment = "value += 9_223_372_036_854_775_807"
        let disabled = "try #when(false)"

        for captureFirst in [true, false] {
            let first = captureFirst ? assignment : disabled
            let second = captureFirst ? disabled : assignment
            // Pending returns to the same turn; completion exits it. These are the two
            // continuations of the original conditional loop.
            let source = """
                @TLAModel
                struct GuardedLoopOverflow {
                    private(set) var value = 1
                    private(set) var unread = 0

                    @TLAName("loop") @Process private static func run() async throws { try await advance() }

                    @Step private mutating func advance() throws -> Progress<Void> {
                        if value < 2 {
                            unread = 7
                            \(first)
                            \(second)
                            return .pending
                        } else {
                            return .completed()
                        }
                    }
                }
                """
            let turn = try CheckedTurn(source: source, declaration: "GuardedLoopOverflow")
            let checks = turn.exported.checks
            #expect(turn.bundle.cfg.contains("INVARIANT TypeOK"))
            #expect(turn.bundle.cfg.contains("INVARIANT advance_defined") == captureFirst)
            #expect(checks.actionFailure.count == (captureFirst ? 1 : 0))
            #expect(checks.actionSites.count == (captureFirst ? 1 : 0))
            #expect(checks.actionBefore.count == (captureFirst ? 1 : 0))
            let safe = try turn.safety("advance")
            guard captureFirst else {
                #expect(safe == "TRUE")
                continue
            }
            try #require(turn.bundle.usesConfiguredInt64)
            let word = ConfiguredInt64.literal
            let selected = "__SwiftIntLess(value, \(word(2)))"
            let overflow = "__SwiftIntCanAdd(value, \(word(Int.max)))"
            let predicate = try turn.definition(safe)
            #expect(predicate == "position = \"advance\" => (\(selected) => \(overflow))")
            let action = try turn.definition(turn.action("advance"))
            #expect(action.hasPrefix("IF \(safe) THEN"))
            let sites = try turn.definition(turn.sites("advance"))
            #expect(sites.contains("branch |-> <<0>>, site |-> 1, target |-> 0"))
            #expect(sites.contains("before |-> <<[binding |-> 0, target |-> 1]>>"))
            #expect(try turn.definition(turn.before("advance")) == "<<\(word(7))>>")
            let payload = try turn.definition(turn.failure("advance"))
            #expect(payload == "<<\"integerOverflow.addition\", <<value, \(word(Int.max))>>>>")
        }
    }
}
