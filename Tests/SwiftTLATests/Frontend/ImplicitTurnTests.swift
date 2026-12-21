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
