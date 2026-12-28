@testable import SwiftTLA
import Testing

struct CurrentInputTests {
    /// Only take(0) is enabled at the start. Only take(1) can reach the last state.
    private func reachesTwo<Top: _LinkedComposable>(_ top: Top) throws {
        var inputs: [Top._Input] = []
        try top._visitLinkedInputs { inputs.append($0) }
        let composition = try #require(LinkedComposition(composing: top, inputs: inputs))
        let graph = try composition.explore(maximumStates: 3)
        #expect(graph.starts == [0])
        #expect(graph.states.count == 3)
        #expect(graph.edges.map(\.from) == [0, 1])
        #expect(graph.edges.map(\.to) == [1, 2])
        #expect(graph.edges.map(\.step) == inputs.map { Top._linkedName($0) })
    }

    @Test func single() throws {
        let start = try #require(try GrowingInput.Machine.initialMachines().first)
        try reachesTwo(try start._systemModel())
    }

    @Test func holder() throws {
        let start = try #require(try GrowingHolder.Machine.initialMachines().first)
        try reachesTwo(try start._systemModel())
    }

    @Test func explicitInputsStillLimitTheSearch() throws {
        let inputs = [GrowingInput.Machine.Action.take(value: 0)]
        let top = GrowingInput()
        let composition = try #require(LinkedComposition(composing: top, inputs: inputs.map(GrowingInput._linkedInput)))
        let graph = try composition.explore(maximumStates: 2)
        #expect(graph.starts == [0])
        #expect(graph.states.count == 2)
        #expect(graph.edges.map(\.from) == [0])
        #expect(graph.edges.map(\.to) == [1])
    }
}
