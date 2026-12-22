import Testing
@testable import UpstreamParity

struct GraphMismatchPathTests {
    @Test("a path is shortest and picks the smaller action and state when two ways are equally short")
    func picksTheFirstShortestWay() throws {
        let states = (0..<5).map { CanonicalState(bindings: ["x": .integer($0)]) }
        let graph = try CanonicalGraph(initialStates: [states[1], states[0]], states: states, edges: [
            .init(source: states[0].key, action: "b", target: states[2].key),
            .init(source: states[0].key, action: "a", target: states[2].key),
            .init(source: states[1].key, action: "a", target: states[2].key),
            .init(source: states[2].key, action: "a", target: states[3].key),
            .init(source: states[1].key, action: "z", target: states[3].key)
        ])
        let path = try graphPath(to: states[2].key, in: graph)
        try GraphTrace(id: "path", steps: path).validate(in: graph)
        #expect(throws: EvidenceFormatError.self) { try graphPath(to: states[4].key, in: graph) }
        #expect(path
            == [.init(state: states[0].key, action: nil), .init(state: states[2].key, action: "a")])
        #expect(try graphPath(to: states[3].key, in: graph)
            == [.init(state: states[1].key, action: nil), .init(state: states[3].key, action: "z")])
        #expect(try graphPath(to: states[1].key, in: graph) == [.init(state: states[1].key, action: nil)])
    }
}
