@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

struct CallCycleTests {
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
    func identifiesRecursiveNodes() throws {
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
