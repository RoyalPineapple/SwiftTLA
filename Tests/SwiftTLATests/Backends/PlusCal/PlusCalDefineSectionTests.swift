import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

/// The choice and order of the PlusCal `define` section that `IRProgram.plusCalDefineSection` ran
/// before the generated machines replaced it, over function numbers. Kept here only as the witness. A
/// defined function stays in the section when it does not reach itself and no function outside the
/// section calls it; the section is written callees first, from each member in number order.
private func handWrittenDefineSection(_ callees: [[Int]], defined: Set<Int>) -> [Int] {
    let callees = Dictionary(uniqueKeysWithValues: callees.enumerated().map { ($0 + 1, Set($1)) })
    func reaches(_ target: Int, from start: Int) -> Bool {
        var pending = Array(callees[start] ?? [])
        var visited: Set<Int> = []
        while let current = pending.popLast() {
            if current == target { return true }
            if visited.insert(current).inserted { pending += callees[current] ?? [] }
        }
        return false
    }
    var section = defined.filter { !reaches($0, from: $0) }
    var changed = true
    while changed {
        changed = false
        for (caller, called) in callees where !section.contains(caller) {
            let reached = called.intersection(section)
            guard !reached.isEmpty else { continue }
            section.subtract(reached)
            changed = true
        }
    }
    var ordered: [Int] = []
    var placed: Set<Int> = []
    func place(_ id: Int) {
        guard placed.insert(id).inserted else { return }
        for callee in (callees[id] ?? []).intersection(section).sorted() { place(callee) }
        ordered.append(id)
    }
    for id in section.sorted() { place(id) }
    return ordered
}

/// Every set of node numbers on `count` nodes.
private func subsets(count: Int) -> [Set<Int>] {
    (0..<(1 << count)).map { chosen in Set((0..<count).filter { chosen & (1 << $0) != 0 }.map { $0 + 1 }) }
}

/// The PlusCal module writes in its `define` section the defined functions that do not reach themselves
/// and that no function outside the section calls, callees first. The choice and the order are the ones
/// the hand-written fixed point and depth-first placement gave.
struct PlusCalDefineSectionTests {
    @Test("the section is the hand-written one on every call graph of up to three functions and every defined set",
          arguments: 0...3)
    func agreesOnEverySmallGraph(count: Int) throws {
        for graph in NumberedDependencies.all(count: count) {
            for defined in subsets(count: count) {
                #expect(try ExportGraph.defineSection(callees: graph, defined: defined)
                    == handWrittenDefineSection(graph, defined: defined), "\(graph), \(defined)")
            }
        }
    }

    @Test("the section is the hand-written one on every call graph of four functions, all or two of them defined")
    func agreesOnEveryGraphOfFour() throws {
        for graph in NumberedDependencies.all(count: 4) {
            for defined: Set<Int> in [[1, 2, 3, 4], [1, 3]] {
                #expect(try ExportGraph.defineSection(callees: graph, defined: defined)
                    == handWrittenDefineSection(graph, defined: defined), "\(graph), \(defined)")
            }
        }
    }

    @Test("the section is the hand-written one on seeded random call graphs")
    func agreesOnRandomGraphs() throws {
        var generator = SeededGenerator(state: 0xDEF1_5EC7)
        for round in 0..<300 {
            let count = Int.random(in: 0...30, using: &generator)
            let graph = NumberedDependencies.random(count: count, density: Int.random(in: 0...3, using: &generator),
                                                    acyclic: round % 3 != 0, using: &generator)
            let defined = Set((1...max(count, 1)).prefix(count).filter { _ in Int.random(in: 0...2, using: &generator) > 0 })
            #expect(try ExportGraph.defineSection(callees: graph, defined: defined)
                == handWrittenDefineSection(graph, defined: defined), "\(graph), \(defined)")
        }
    }

    @Test("Mutual recursion keeps its reachable helpers outside define and leaves independent definitions ordered")
    func excludesCalleesOfMutualRecursion() throws {
        // 1 and 2 form a cycle. 2 calls 3, which calls 4. 5 calls the
        // recursive 1, but has no incoming edge from the cycle.
        // 6 and 7 are independent. 8 calls 7 and 6 in number order.
        let graph = [[2], [1, 3], [4], [], [1], [], [], [6, 7]]
        let defined: Set<Int> = Set(1...8)
        let expected = [5, 6, 7, 8]
        #expect(handWrittenDefineSection(graph, defined: defined) == expected)
        #expect(try ExportGraph.defineSection(callees: graph, defined: defined) == expected)
    }

    @Test("hand-written sections: callees first, no recursion, nothing called from outside")
    func handWrittenSections() throws {
        // 1 calls 3, 3 calls 2: all defined, written 2, 3, 1.
        #expect(try ExportGraph.defineSection(callees: [[3], [], [2]], defined: [1, 2, 3]) == [2, 3, 1])
        // 2 calls itself; 1 calls 2, so 2 is out by recursion and 1 stays.
        #expect(try ExportGraph.defineSection(callees: [[2], [2]], defined: [1, 2]) == [1])
        // 3 is not defined and calls 2, so 2 cannot be in the section; neither can 1, which 2 calls.
        #expect(try ExportGraph.defineSection(callees: [[], [1], [2], []], defined: [1, 2, 4]) == [4])
        // 1 and 2 call each other: both reach themselves.
        #expect(try ExportGraph.defineSection(callees: [[2], [1], []], defined: [1, 2, 3]) == [3])
        #expect(try ExportGraph.defineSection(callees: [], defined: []) == [])
    }
}
