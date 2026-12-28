@testable import SwiftTLA
import Testing

struct CurrentInputTests {
    /// Only take(0) is enabled at the start. Only take(1) can reach the last state.
    private func reachesTwo<Top: _LinkedComposable>(_ top: Top) throws {
        var inputs: [Top._Input] = []
        try top._visitLinkedInputs { inputs.append($0) }
        let composition = try #require(LinkedComposition(composing: top, inputs: inputs))
        let graph = try composition.explore(maximumStates: 3)
        let start = try #require(graph.starts.first)
        let first = try #require(graph.edges.first(where: { $0.from == start })?.to)
        let second = try #require(graph.edges.first(where: { $0.from == first })?.to)
        #expect(second != first && second != start)
        #expect(!graph.edges.contains { $0.from == second })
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
        let start = try #require(graph.starts.first)
        let first = try #require(graph.edges.first(where: { $0.from == start })?.to)
        #expect(!graph.edges.contains { $0.from == first })
    }
}
