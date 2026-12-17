@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

/// The one answer to "is this function recursive": `CallCycles` runs the generated
/// `StronglyConnectedComponents` machine once over a call graph. It must give what each hand-written search
/// gave (`HandWrittenCallCycles`), on every graph of up to four nodes and on random larger ones.
struct CallCycleTests {
    /// The fixtures number nodes from one; `CallCycles` numbers them from zero.
    private static func fromZero(_ graph: [[Int]]) -> [[Int]] { graph.map { $0.map { $0 - 1 } } }

    private static func expectAgreement(_ successors: [[Int]]) throws {
        let cycles = try CallCycles(successors: successors)
        #expect(cycles.recursive == HandWrittenCallCycles.recursive(successors), "\(successors)")
        for node in successors.indices {
            let cycle = cycles.cycle(through: node)
            let witness = HandWrittenCallCycles.cycle(through: node, successors: successors)
            #expect(Set(cycle) == Set(witness) && cycle.count == witness.count, "\(successors) node \(node)")
            #expect(cycle.first == witness.first, "\(successors) node \(node)")
            #expect((cycle.count > 1) == HandWrittenCallCycles.reachedAgainThroughAnother(node, successors: successors),
                    "\(successors) node \(node)")
        }
    }

    @Test("recursive nodes and cycles are the ones the hand-written searches found, on every graph of up to four nodes",
          arguments: 0...4)
    func agreesOnEverySmallGraph(count: Int) throws {
        for graph in NumberedDependencies.all(count: count) { try Self.expectAgreement(Self.fromZero(graph)) }
    }

    @Test("recursive nodes agree with the hand-written searches on seeded random graphs with repeated calls and self-calls")
    func agreesOnRandomGraphs() throws {
        var generator = SeededGenerator(state: 0xCA11_C7C1)
        for _ in 0..<200 {
            let count = Int.random(in: 1...30, using: &generator)
            let graph = LivenessGraphs.random(count: count, density: Int.random(in: 0...3, using: &generator),
                                              using: &generator)
            try Self.expectAgreement(Self.fromZero(graph))
        }
    }

    @Test("A call in a domain guard can complete a cycle through another function body")
    func includesCallsFromDomainGuards() throws {
        let first = ResolvedFunctionID(ordinal: 0)
        let second = ResolvedFunctionID(ordinal: 1)
        let functions: [ResolvedFunction] = [
            .init(signature: .init(formals: []), resultType: .bool,
                  body: .init(operation: .value(.boolean(true)), resultType: .bool, children: []),
                  domainGuard: .init(operation: .call(second), resultType: .bool, children: [])),
            .init(signature: .init(formals: []), resultType: .bool,
                  body: .init(operation: .call(first), resultType: .bool, children: []), domainGuard: nil),
        ]
        #expect(functions[0].callees == [second])
        #expect(functions[1].callees == [first])
        #expect(try CallCycles(functions: functions).recursive == [0, 1])
    }

    @Test("a self-call makes a node recursive with a cycle of its own; a call to a recursive node does not")
    func handWrittenExpectations() throws {
        // 0 calls itself; 1 and 2 call each other; 3 calls 1 and is on no cycle; 4 calls nothing.
        let cycles = try CallCycles(successors: [[0], [2], [1], [1], []])
        #expect(cycles.recursive == [0, 1, 2])
        #expect(cycles.cycle(through: 0) == [0])
        #expect(cycles.cycle(through: 1) == [1, 2])
        #expect(cycles.cycle(through: 2) == [2, 1])
        #expect(cycles.cycle(through: 3) == [])
        #expect(cycles.cycle(through: 4) == [])
        #expect(try CallCycles(successors: []).recursive.isEmpty)
    }
}
