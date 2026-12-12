import Testing
@testable import UpstreamParity

/// The path a graph mismatch trace starts with is the one the hand-written breadth-first search found:
/// the same states, the same actions, and a refusal for the same unreachable states. Each path is a
/// trace of the graph.
struct GraphMismatchPathTests {
    private func expectSamePath(to target: CanonicalStateKey, in graph: CanonicalGraph) throws {
        let expected = try? handWrittenGraphPath(to: target, in: graph)
        guard let expected else {
            #expect(throws: EvidenceFormatError.self) { try graphPath(to: target, in: graph) }
            return
        }
        let path = try graphPath(to: target, in: graph)
        #expect(path == expected, "\(graph.edges.sorted()) to \(target)")
        try GraphTrace(id: "path", steps: path).validate(in: graph)
    }

    @Test("every path agrees with the hand-written search on every graph of three states")
    func agreesOnEveryThreeStateGraph() throws {
        for graph in try MismatchGraphs.everyThreeStateGraph() {
            for target in graph.sortedStateKeys { try expectSamePath(to: target, in: graph) }
        }
    }

    @Test("every path agrees with the hand-written search on seeded graphs with parallel edges")
    func agreesOnRandomGraphs() throws {
        var generator = SeededGenerator(state: 0x6A7B_50A1)
        for _ in 0..<300 {
            let graph = try MismatchGraphs.random(count: Int.random(in: 1...12, using: &generator), using: &generator)
            for target in graph.sortedStateKeys { try expectSamePath(to: target, in: graph) }
        }
    }

    @Test("a path is shortest and picks the smaller action and state when two ways are equally short")
    func picksTheFirstShortestWay() throws {
        let states = MismatchGraphs.states(4)
        let graph = try CanonicalGraph(initialStates: [states[1], states[0]], states: states, edges: [
            .init(source: states[0].key, action: "b", target: states[2].key),
            .init(source: states[0].key, action: "a", target: states[2].key),
            .init(source: states[1].key, action: "a", target: states[2].key),
            .init(source: states[2].key, action: "a", target: states[3].key),
            .init(source: states[1].key, action: "z", target: states[3].key)
        ])
        #expect(try graphPath(to: states[2].key, in: graph)
            == [.init(state: states[0].key, action: nil), .init(state: states[2].key, action: "a")])
        #expect(try graphPath(to: states[3].key, in: graph)
            == [.init(state: states[1].key, action: nil), .init(state: states[3].key, action: "z")])
        #expect(try graphPath(to: states[1].key, in: graph) == [.init(state: states[1].key, action: nil)])
    }
}
