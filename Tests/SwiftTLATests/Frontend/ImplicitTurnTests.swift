import Foundation
import SwiftParser
import SwiftSyntax
import enum SwiftTLAGateCore.Gate
import Testing
@testable import CheckFixtures
@_spi(Checking) @testable import SwiftTLA
import SwiftTLATesting

struct ImplicitTurnTests {
    @Test func aBranchAndHelperCommitOneAnswerWithoutIntermediatePositions() throws {
        let start = try ImplicitReservation(configuredWith: .init())
        let graph = try ReachabilityGraph(initialMachines: [start], maximumStates: 3)
        #expect(graph.transitions.count == 2)
        for (source, edges) in graph.transitions {
            #expect(source.reserved == source.answered)
            try #require(edges.count == 1)
            let edge = try #require(edges.first)
            #expect(edge.target.reserved && edge.target.answered)
            #expect((edge.target == source) == source.answered)
        }
        var live = start
        var schedule = _TurnOrder()
        try MachineRun.run(&live, input: nil, schedule: &schedule, everyStep: true) { _, step in
            #expect(step.reserved && step.answered)
        }
        #expect(schedule.execution.committed == 1)
        #expect(live.reserved && live.answered)
        var resumed = _TurnOrder()
        try MachineRun.run(&live, input: nil, schedule: &resumed, everyStep: true) { _, _ in
            Issue.record("Resuming a completed reservation committed another step")
        }
        #expect(resumed.execution.committed == 0)
    }

    /// Swift runs from one await to the next one it reaches: the start up to `credit`, then `credit` with the code
    /// after it, which reads the saved value.
    @Test func aNamedStepKeepsBothBoundariesAndTheExactSavedValue() throws {
        var machine = try ImplicitTransfer(configuredWith: .init())
        for (balance, done) in [(7, false), (10, true)] {
            let actions = try machine.enabledActions()
            try #require(actions.count == 1)
            let action = try #require(actions.first)
            #expect((action == .credit) == (balance == 10))
            try machine.step(action)
            #expect(machine.balance == balance)
            #expect(machine.done == done)
        }
        #expect(try machine.enabledActions() == [.Terminating])
    }
}

extension ImplicitTurnTests {
    /// Waiting for `decide`, waiting for `named`, finished: the join after the `if` runs in `named`'s step.
    @Test func aResumedBranchCommitsItsSynchronousSuffixBeforePublication() throws {
        let graph = try ReachabilityGraph(initialMachines: ImplicitJoin.initialMachines(), maximumStates: 5)
        #expect(graph.transitions.count == 3)
        #expect(graph.transitions.keys.allSatisfy { $0.first == $0.second })
        #expect(graph.transitions.keys.contains { $0.second })
    }

    /// `decide` and all the code after it are one step: no state shows `count == 1`.
    @Test func aGuardDoesNotPublishTheTemporaryValue() throws {
        let graph = try ReachabilityGraph(initialMachines: ImplicitGuard.initialMachines(), maximumStates: 4)
        #expect(graph.transitions.count == 2)
        #expect(Set(graph.transitions.keys.map(\.count)) == [0, 2])
    }

    /// Start, waiting for `named` with 7 observed, finished with 8.
    @Test func aLexicalValueStillShadowsAFieldAfterTheAwait() throws {
        let graph = try ReachabilityGraph(initialMachines: ImplicitShadow.initialMachines(), maximumStates: 5)
        #expect(graph.transitions.count == 3)
        #expect(graph.transitions.keys.allSatisfy { $0.saved == 99 })
        #expect(Set(graph.transitions.keys.map(\.observed)) == [0, 7, 8])
    }
}

extension ImplicitTurnTests {
    @Test func falseAndZeroSurviveSuspensionAndFailTheClaim() throws {
        let start = try ImplicitDecline(configuredWith: .init())
        let safe = try start.checkReport(properties: [.Consistent], checkDeadlock: true, maximumStates: 6)
        guard case .exhausted = safe.outcome else {
            Issue.record("Expected every committed state to be consistent")
            return
        }
        let negative = try start.checkReport(properties: [.AlwaysPositive], checkDeadlock: true, maximumStates: 6)
        guard case .counterexample(let witness) = negative.outcome else {
            Issue.record("The returned zero must violate AlwaysPositive")
            return
        }
        #expect(witness.violations == [.invariant(.AlwaysPositive)])
        // Waiting for `decline`, then for `quote`, then finished: each reply runs with the code after it.
        #expect(witness.trace.map(\.state.accepted) == [true, false, false])
        #expect(witness.trace.map(\.state.score) == [9, 9, 0])
        #expect(witness.trace.map(\.state.answered) == [false, false, true])
    }
}

extension ImplicitTurnTests {
    @Test func swiftTurnsReadPriorWritesButPublishOnlyTheFinalValues() throws {
        let inferred = try ImplicitSettlement(configuredWith: .init())
        let named = try NamedSettlement(configuredWith: .init())
        #expect(try named.enabledActions() == [.settle])
        let first = try ReachabilityGraph(initialMachines: [inferred], maximumStates: 3)
        let second = try ReachabilityGraph(initialMachines: [named], maximumStates: 3)
        #expect(first.transitions.count == 2)
        #expect(second.transitions.count == 2)
        for (source, edges) in first.transitions {
            try #require(edges.count == 1)
            let edge = try #require(edges.first)
            #expect(edge.target.count == 8 && edge.target.observed == 4)
            #expect((source == edge.target) == (source.count == 8))
        }
        for (source, edges) in second.transitions {
            try #require(edges.count == 1)
            let edge = try #require(edges.first)
            #expect(edge.target.count == 8 && edge.target.observed == 4)
            #expect((source == edge.target) == (source.count == 8))
        }
        var implicitLive = inferred
        var namedLive = named
        var implicitOrder = _TurnOrder()
        var namedOrder = _TurnOrder()
        var published: [[Int]] = []
        try MachineRun.run(&implicitLive, input: nil, schedule: &implicitOrder, everyStep: true) { _, step in
            published.append([step.count, step.observed])
        }
        try MachineRun.run(&namedLive, input: nil, schedule: &namedOrder, everyStep: true) { _, step in
            published.append([step.count, step.observed])
        }
        #expect(implicitOrder.execution.committed == 1 && namedOrder.execution.committed == 1)
        #expect(published == [[8, 4], [8, 4]])
        #expect(implicitLive.count == 8 && implicitLive.observed == 4)
        #expect(namedLive.count == 8 && namedLive.observed == 4)
    }
}

extension ImplicitTurnTests {
    @Test func aJoinedRequestArgumentParsesAsAConditionalInSwift() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("CheckFixtures/DirectedCallsFixtures.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        let declarations = Parser.parse(source: source).statements.compactMap { $0.item.as(StructDeclSyntax.self) }
        let client = try #require(declarations.first { $0.name.text == "MeterClient" })
        let checked = Gate.check(declaration: client)
        let requests = checked.linkedCalls.values.map(\.invocation.call)
        let request = try #require(requests.first { $0.arguments.first?.expression.is(TernaryExprSyntax.self) == true })
        let parsed = Parser.parse(source: request.trimmedDescription)
        #expect(!parsed.hasError, "\(request)")
        let tokens = parsed.tokens(viewMode: .sourceAccurate).map(\.tokenKind)
        #expect(tokens.contains(.infixQuestionMark))
        #expect(!tokens.contains(.postfixQuestionMark))
    }
}

extension ImplicitTurnTests {
    /// Waiting for `start`, waiting for `tick`, finished: `work`'s code before its await runs in `start`'s step.
    @Test func aProcedureEntersInItsCallersStep() throws {
        let start = try ImplicitProcedureEntry(configuredWith: .init())
        let graph = try ReachabilityGraph(initialMachines: [start], maximumStates: 5)
        #expect(graph.transitions.count == 3)
        #expect(graph.transitions.keys.allSatisfy { !$0.flag })
        let report = try start.checkReport(properties: [.SawFlag], checkDeadlock: false, maximumStates: 5)
        #expect(report.selectionSummary == .failed)
    }

    /// The holder takes the member's whole step at once, so no state shows `flag`.
    @Test func aHeldMemberRunsItsPassedThroughTurnsInOneStep() async throws {
        let report = try await #check(HeldImplicitNestedIf.self, failing: \.sawFlag)
        #expect(report.outcome == .violated("sawFlag"))
        #expect(report.distinctStates == 2)
    }

    /// The assert fails its own claim from the step that runs it, and holds when no step makes it false.
    @Test(arguments: [(4, true), (2, false)])
    func anAssertInAPassedThroughTurnIsItsOwnClaim(reply: Int, fails: Bool) throws {
        let start = try ImplicitAssertJoin(configuredWith: .init(reply: reply))
        let report = try start.checkReport(properties: [.__pcal_assert_0], checkDeadlock: true, maximumStates: 5)
        if fails {
            guard case .counterexample(let witness) = report.outcome else {
                Issue.record("Expected the assert to fail: \(report)")
                return
            }
            #expect(witness.violations == [.invariant(.__pcal_assert_0)])
        } else {
            guard case .exhausted = report.outcome else {
                Issue.record("Expected the assert to hold: \(report)")
                return
            }
        }
    }
}

extension ImplicitTurnTests {
    /// A family's chained turns compile and take the states Swift's steps give, alone and held.
    @Test func aFamilyBranchThatAwaitsChainsPerId() async throws {
        let alone = try await #check(ImplicitFamilyBranch.self)
        #expect(alone.outcome == .held)
        #expect(alone.distinctStates == 12)
        let held = try await #check(HeldImplicitFamilyBranch.self)
        #expect(held.outcome == .held)
        #expect(held.distinctStates == 12)
    }
}
