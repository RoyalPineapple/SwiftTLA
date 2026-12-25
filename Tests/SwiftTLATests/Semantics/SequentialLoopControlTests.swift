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
        // The shared process representation carries a position. No transition can reach Done.
        let advance = try turn.definition(turn.action("advance"))
        #expect(try turn.definition("Init").contains(#"position = "advance""#))
        #expect(advance.contains(#"position = "advance""#))
        #expect(advance.contains("value < 1"))
        #expect(advance.contains(#"position' = "advance""#))
        #expect(!advance.contains(#""Done""#))
        #expect(try turn.definition(turn.action("Terminating")).contains(#"position = "Done""#))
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

    /// A guard after a write is a compile error; a guard first leaves nothing to report.
    @Test("A loop step refuses before its first write, so a disabled step reports no failure")
    func refusesBeforeTheFirstWrite() throws {
        func source(_ body: String) -> String {
            """
            @TLAModel
            struct GuardedLoopOverflow {
                private(set) var value = 1
                private(set) var unread = 0

                @TLAName("loop") @Process private static func run() async throws { try await advance() }

                @Step private mutating func advance() throws -> Progress<Void> {
                    if value < 2 {
                        \(body)
                        return .pending
                    } else {
                        return .completed()
                    }
                }
            }
            """
        }
        let late = source("unread = 7\n value += 9_223_372_036_854_775_807\n try #when(false)")
        #expect(gateRefusals(source: late).contains { $0.hasPrefix("`try #when` comes before the first assignment") })

        let turn = try CheckedTurn(source: source("try #when(false)\n unread = 7\n value += 9_223_372_036_854_775_807"),
            declaration: "GuardedLoopOverflow")
        let checks = turn.exported.checks
        #expect(turn.bundle.cfg.contains("INVARIANT TypeOK"))
        #expect(!turn.bundle.cfg.contains("INVARIANT advance_defined"))
        #expect(checks.actionFailure.isEmpty && checks.actionSites.isEmpty && checks.actionBefore.isEmpty)
        #expect(try turn.safety("advance") == "TRUE")
    }
}
