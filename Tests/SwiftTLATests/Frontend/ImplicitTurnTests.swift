import Foundation
import SwiftParser
import SwiftSyntax
import enum SwiftTLAGateCore.Gate
import Testing
@testable import SwiftTLA

struct ImplicitTurnTests {
    @Test func aBranchAndHelperCommitOneAnswerWithoutIntermediatePositions() throws {
        let start = try ImplicitReservation.Machine.makeMachine()
        let graph = try ReachabilityGraph(initialMachines: [start], maximumStates: 3)
        #expect(graph.transitions.count == 2)
        for (source, edges) in graph.transitions {
            #expect(source.state.reserved == source.state.answered)
            try #require(edges.count == 1)
            let edge = try #require(edges.first)
            #expect(edge.target.state.reserved && edge.target.state.answered)
            #expect((edge.target == source) == source.state.answered)
        }
        let live = try #require(try start._liveInsideOutcomes(1).first)
        #expect(live.machine.state.reserved && live.machine.state.answered)
        #expect(try live.machine._liveInsideOutcomes(1).isEmpty)
    }

    @Test func aNamedStepKeepsBothBoundariesAndTheExactSavedValue() throws {
        var machine = try ImplicitTransfer.Machine.makeMachine()
        for (balance, done) in [(7, false), (8, false), (10, true)] {
            let actions = try machine.enabledActions()
            try #require(actions.count == 1)
            let action = try #require(actions.first)
            #expect((action == .credit) == (balance == 8))
            try machine.step(action)
            #expect(machine.state.balance == balance)
            #expect(machine.state.done == done)
        }
        #expect(try machine.enabledActions() == [.Terminating])
    }

    @Test func refusalAfterAnInferredWritePublishesNothing() throws {
        let start = try RefusedImplicitTransfer.Machine.makeMachine()
        #expect(try start.enabledActions().isEmpty)
        #expect(try start._liveInsideOutcomes(1).isEmpty)
        #expect(start.state.balance == 0)
    }
}

extension ImplicitTurnTests {
    @Test func aResumedBranchCommitsItsSynchronousSuffixBeforePublication() throws {
        let graph = try ReachabilityGraph(initialMachines: ImplicitJoin.Machine.initialMachines(), maximumStates: 5)
        #expect(graph.transitions.count == 4)
        #expect(graph.transitions.keys.allSatisfy { $0.state.first == $0.state.second })
        #expect(graph.transitions.keys.contains { $0.state.second })
    }

    @Test func aGuardDoesNotPublishTheTemporaryValue() throws {
        let graph = try ReachabilityGraph(initialMachines: ImplicitGuard.Machine.initialMachines(), maximumStates: 4)
        #expect(graph.transitions.count == 3)
        #expect(Set(graph.transitions.keys.map(\.state.count)) == [0, 2])
    }

    @Test func aLexicalValueStillShadowsAFieldAfterTheAwait() throws {
        let graph = try ReachabilityGraph(initialMachines: ImplicitShadow.Machine.initialMachines(), maximumStates: 5)
        #expect(graph.transitions.count == 4)
        #expect(graph.transitions.keys.allSatisfy { $0.state.saved == 99 })
        #expect(Set(graph.transitions.keys.map(\.state.observed)) == [0, 7, 8])
    }
}

extension ImplicitTurnTests {
    @Test func falseAndZeroSurviveSuspensionAndReplayTheFailedClaim() throws {
        let start = try ImplicitDecline.Machine.makeMachine()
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
        #expect(witness.trace.map(\.state.state.accepted) == [true, true, false, false, false])
        #expect(witness.trace.map(\.state.state.score) == [9, 9, 9, 9, 0])
        #expect(witness.trace.map(\.state.state.answered) == [false, false, false, false, true])
        let arrival = try #require(witness.trace.last?.state)
        #expect(try start.replay(witness).snapshot == arrival)
        #expect(try witness.replay(from: start).machine.snapshot == arrival)
    }
}

extension ImplicitTurnTests {
    @Test func swiftTurnsReadPriorWritesButPublishOnlyTheFinalValues() throws {
        let inferred = try ImplicitSettlement.Machine.makeMachine()
        let named = try NamedSettlement.Machine.makeMachine()
        #expect(try named.enabledActions() == [.settle])
        let first = try ReachabilityGraph(initialMachines: [inferred], maximumStates: 3)
        let second = try ReachabilityGraph(initialMachines: [named], maximumStates: 3)
        #expect(first.transitions.count == 2)
        #expect(second.transitions.count == 2)
        for (source, edges) in first.transitions {
            try #require(edges.count == 1)
            let edge = try #require(edges.first)
            #expect(edge.target.state.count == 8 && edge.target.state.observed == 4)
            #expect((source == edge.target) == (source.state.count == 8))
        }
        for (source, edges) in second.transitions {
            try #require(edges.count == 1)
            let edge = try #require(edges.first)
            #expect(edge.target.state.count == 8 && edge.target.state.observed == 4)
            #expect((source == edge.target) == (source.state.count == 8))
        }
        let implicitLive = try #require(try inferred._liveInsideOutcomes(1).first)
        let namedLive = try #require(try named._liveInsideOutcomes(1).first)
        #expect(implicitLive.machine.state.count == 8 && implicitLive.machine.state.observed == 4)
        #expect(namedLive.machine.state.count == 8 && namedLive.machine.state.observed == 4)
    }
}

extension ImplicitTurnTests {
    @Test func aJoinedRequestArgumentParsesAsAConditionalInSwift() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("TestingTests/DirectedCallsFixtures.swift")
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
