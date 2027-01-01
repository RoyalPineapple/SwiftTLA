import Foundation
import SwiftTLA
import Testing
@testable import SwiftTLACompiler

struct TypedProcessTransitionTests {
    private let fixture = "TypedProcessTransitionFixtures.swift"

    @Test("The customer process exposes the same complete turn to public send and native checking")
    func customerTurnClient() throws {
        let source = try String(contentsOf: testSourceFile(fixture), encoding: .utf8)
        let result = try runClient(source)
        try #require(result.status == 0, "\(result.output)")
        #expect(result.output.split(whereSeparator: \.isNewline).map(String.init) == [
            "customer oracle: two starts, collect and finish once, terminal self-loop"
        ])
    }

    @Test("Pinned TLC sees the customer turns, their control locations, and the same earlier write on overflow",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredCustomerTurns() throws {
        let turn = try CheckedTurn(machine: TypedCustomerTurn.self, in: fixture)
        let bundle = turn.bundle
        try #require(bundle.usesConfiguredInt64)
        guard case let .compiled(_, _, imports) = bundle.provenance else {
            Issue.record("Expected compilation provenance for the customer's actual TLC inputs")
            return
        }
        let collect = try turn.action("collect")
        let finish = try turn.action("finish")
        let terminating = try turn.action("Terminating")
        let safe = try turn.safety("collect")
        let failure = try turn.failure("collect")
        let prefix = try turn.before("collect")
        let n = ConfiguredInt64.literal
        let wrapper = "TypedCustomerTurnContract"
        let probe = #"""
            ---- MODULE \#(wrapper) ----
            EXTENDS \#(bundle.root.name), TLC
            ReachesOverflow == position = "collect" /\ ticket = \#(n(Int.max))
            ExpectedSnapshot ==
                /\ ticket \in {\#(n(7)), \#(n(Int.max))}
                /\ (CASE position = "collect" -> receipt = \#(n(0)) /\ trail = \#(n(0))
                      [] position = "finish" -> ticket = \#(n(7)) /\ receipt = \#(n(8)) /\ trail = \#(n(19))
                      [] position = "Done" -> ticket = \#(n(7)) /\ receipt = \#(n(8)) /\ trail = \#(n(8))
                      [] OTHER -> FALSE)
                /\ (ENABLED \#(collect)) = (position = "collect" /\ ticket = \#(n(7)))
                /\ (ENABLED \#(finish)) = (position = "finish")
                /\ (ENABLED \#(terminating)) = (position = "Done")
            ExpectedFailure ==
                /\ (~\#(safe)) = ReachesOverflow
                /\ (ReachesOverflow => /\ \#(failure) = <<"integerOverflow.addition", <<\#(n(Int.max)), \#(n(1))>>>>
                                       /\ \#(prefix) = <<\#(n(19))>>)
            ExpectedEdge ==
                \/ (\#(collect) /\ position = "collect" /\ position' = "finish")
                \/ (\#(finish) /\ position = "finish" /\ position' = "Done")
                \/ (\#(terminating) /\ position = "Done" /\ UNCHANGED vars)
            ExpectedTrace == [][ExpectedEdge]_vars
            ExpectedTotal == TLCGet("stats").distinct = 4
            ====
            """#
        let cfg = """
            INIT Init
            NEXT Next
            CHECK_DEADLOCK FALSE
            INVARIANT ExpectedSnapshot
            INVARIANT ExpectedFailure
            PROPERTY ExpectedTrace
            POSTCONDITION ExpectedTotal
            """
        let result = try pinnedTLCRun(modules: bundle.files.map { ($0.name, $0.tla) } + [(wrapper, probe)],
            root: wrapper, cfg: cfg, id: "typed-customer-turn", dependencies: imports + [
                .init(importingModule: wrapper, importedModule: bundle.root.name, structuralPath: [])
            ])
        try #require(result.outcome == .completed, "\(result.output)")
        print("Semantic probe · typed-customer-turn · TLC=two starts, two advancing turns, terminal self-loop and ordered overflow")
    }

    private func runClient(_ source: String, run: Bool = true) throws -> (status: Int32, output: String) {
        try runExternalGeneratedConsumer(files: [("Customer.swift", source), ("Client.swift", Self.client)], run: run)
    }

    private static let client = #"""
        import SwiftTLA

        @main struct Client {
            typealias Customer = TypedCustomerTurn
            typealias Action = Customer.Action

            struct Mismatch: Error { let observation: String }

            static func main() throws {
                do {
                    try checkCustomer()
                    print("customer oracle: two starts, collect and finish once, terminal self-loop")
                } catch let mismatch as Mismatch {
                    print("customer oracle rejected \(mismatch.observation)")
                }
            }

            static func verify(_ condition: Bool, _ observation: String) throws {
                if !condition { throw Mismatch(observation: observation) }
            }

            static func location(_ machine: Customer) throws -> TLAValue? {
                let position = TLAStateProjection.Token(validating: "position")!
                return try machine.formalProjection(of: machine.snapshot).value(for: position)
            }

            static func checkCustomer() throws {
                let starts = try Customer.initialMachines()
                try verify(starts.map(\.ticket).sorted() == [7, Int.max], "initial ticket domain")
                guard let chosen = starts.first(where: { $0.ticket == 7 }) else {
                    throw Mismatch(observation: "missing initial ticket 7")
                }
                var machine = try Customer(validating: chosen)
                try verify(machine == .init(ticket: 7, trail: 0, receipt: 0), "initial state")
                try verify(try location(machine) == .string("collect"), "initial control")
                let refused = machine.snapshot
                do {
                    try machine.step(.finish)
                    throw Mismatch(observation: "finish was admitted before collect")
                } catch GeneratedMachineError.noMatchingSuccessor {}
                try verify(machine.snapshot == refused, "refusal changed the first snapshot")

                try send(.collect, on: &machine, trail: 19, next: "finish")
                try send(.finish, on: &machine, trail: 8, next: "Done")
                let done = machine.snapshot
                try send(.Terminating, on: &machine, trail: 8, next: "Done")
                try verify(machine.snapshot == done, "terminal action changed the complete snapshot")
            }

            static func send(_ action: Action, on machine: inout Customer, trail: Int, next: String) throws {
                let before = machine.snapshot
                try verify(try machine.enabledActions() == [action], "enabled actions before \(action)")
                var arrivals: [Action: [Customer]] = [:]
                let found = try machine.visitSuccessors { label, result in
                    arrivals[label, default: []].append(result.snapshot)
                    return true
                }
                try verify(found && Set(arrivals.keys) == [action], "visitor action before \(action)")
                try verify(machine.snapshot == before, "visitor changed the live \(action) entry")
                try machine.step(action)
                try verify(machine.ticket == 7 && machine.trail == trail && machine.receipt == 8, "state after \(action)")
                try verify(try location(machine) == .string(next), "control after \(action): expected \(next)")
                try verify(arrivals[action] == [machine.snapshot], "full visitor snapshot after \(action)")
            }
        }
        """#
}
