@testable import SwiftTLA
import Testing

struct CurrentInputTests {
    /// Only take(0) is enabled at the start. Only take(1) can reach the last state.
    private func reachesTwo<M: StateMachine>(_ starts: [M], _ first: M.Action, _ second: M.Action) throws {
        let graph = try ReachabilityGraph(initialMachines: starts, maximumStates: 3)
        try #require(graph.stateCount == 3)
        let rows = graph.states
        #expect(graph.initialStates == [rows[0]])
        #expect(graph.edgeCount == 2)
        #expect(graph.transitions[rows[0]]?.map(\.action) == [first])
        #expect(graph.transitions[rows[0]]?.map(\.target) == [rows[1]])
        #expect(graph.transitions[rows[1]]?.map(\.action) == [second])
        #expect(graph.transitions[rows[1]]?.map(\.target) == [rows[2]])
    }

    @Test func single() throws {
        try reachesTwo(GrowingInput.initialMachines(), .take(value: 0), .take(value: 1))
    }

    @Test func holder() throws {
        try reachesTwo(_CheckedSubject<GrowingHolder>.initialMachines(), .take(value: 0), .take(value: 1))
    }

    @Test func explicitInputDoesNotOfferOtherBindings() throws {
        let start = try #require(try GrowingInput.initialMachines().first)
        let first = try #require(try start.successors(for: .take(value: 0)).first)
        #expect(first.next == 1)
        #expect(try first.successors(for: .take(value: 0)).isEmpty)
        #expect(try first.successors(for: .take(value: 1)).map(\.next) == [2])
    }
}
