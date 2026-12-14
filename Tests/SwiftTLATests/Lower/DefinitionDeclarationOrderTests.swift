import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

/// The ordering of a module's own definitions that `TLASpec.orderedDirectDefinitions` ran before the
/// `DependencyOrder` machine replaced it, over definition numbers. Kept here only as the witness. The
/// definitions that read an instance come after the others; in each group the next definition is the
/// first pending one whose dependencies are all declared. It returns the definitions of the first group
/// that stalls, in declaration order, as `unplaced`.
private func handWrittenDefinitionOrder(_ dependencies: [[Int]], readsInstance: [Bool]) -> ExportGraph.DefinitionOrder {
    let before = dependencies.indices.filter { !readsInstance[$0] }.map { $0 + 1 }
    let after = dependencies.indices.filter { readsInstance[$0] }.map { $0 + 1 }
    func ordered(_ numbers: [Int], declared: Set<Int>) -> (order: [Int], pending: [Int]) {
        var pending = numbers
        var emitted = declared
        var result: [Int] = []
        while let index = pending.firstIndex(where: { dependencies[$0 - 1].allSatisfy(emitted.contains) }) {
            let definition = pending.remove(at: index)
            result.append(definition)
            emitted.insert(definition)
        }
        return (result, pending)
    }
    let first = ordered(before, declared: [])
    guard first.pending.isEmpty else { return .init(unplaced: first.pending) }
    let second = ordered(after, declared: Set(before))
    guard second.pending.isEmpty else { return .init(unplaced: second.pending) }
    return .init(beforeInstances: first.order, afterInstances: second.order)
}

/// Every choice of which definitions read an instance, on `count` definitions.
private func instanceChoices(count: Int) -> [[Bool]] {
    (0..<(1 << count)).map { chosen in (0..<count).map { chosen & (1 << $0) != 0 } }
}

/// A module declares each of its own definitions after the definitions it depends on, with the
/// definitions that read an instance after the instances; it rejects a cycle by listing what it could
/// not place. The order is the one the hand-written scan gave.
struct DefinitionDeclarationOrderTests {
    @Test("the order is the hand-written one on every graph of up to three definitions and every choice of instance readers",
          arguments: 0...3)
    func agreesOnEverySmallGraph(count: Int) throws {
        for graph in NumberedDependencies.all(count: count) {
            for readsInstance in instanceChoices(count: count) {
                #expect(try ExportGraph.definitionOrder(dependencies: graph, readsInstance: readsInstance)
                    == handWrittenDefinitionOrder(graph, readsInstance: readsInstance), "\(graph), \(readsInstance)")
            }
        }
    }

    @Test("the order is the hand-written one on every graph of four definitions, with none or two instance readers")
    func agreesOnEveryGraphOfFour() throws {
        for graph in NumberedDependencies.all(count: 4) {
            for readsInstance in [[false, false, false, false], [false, true, false, true]] {
                #expect(try ExportGraph.definitionOrder(dependencies: graph, readsInstance: readsInstance)
                    == handWrittenDefinitionOrder(graph, readsInstance: readsInstance), "\(graph), \(readsInstance)")
            }
        }
    }

    @Test("the order is the hand-written one on seeded random graphs")
    func agreesOnRandomGraphs() throws {
        var generator = SeededGenerator(state: 0xDEF1_0DE5)
        for round in 0..<300 {
            let count = Int.random(in: 0...30, using: &generator)
            let graph = NumberedDependencies.random(count: count, density: Int.random(in: 0...3, using: &generator),
                                                    acyclic: round % 3 != 0, using: &generator)
            let readsInstance = (0..<count).map { _ in Int.random(in: 0...3, using: &generator) == 0 }
            #expect(try ExportGraph.definitionOrder(dependencies: graph, readsInstance: readsInstance)
                == handWrittenDefinitionOrder(graph, readsInstance: readsInstance), "\(graph), \(readsInstance)")
        }
    }

    @Test("hand-written orders: a dependency first, the first ready definition next, instance readers last")
    func handWrittenOrders() throws {
        // 1 needs 3, 2 needs nothing, 3 needs 2: the scan places 2, then 3, then 1.
        #expect(try ExportGraph.definitionOrder(dependencies: [[3], [], [2]], readsInstance: [false, false, false])
            == .init(beforeInstances: [2, 3, 1], afterInstances: []))
        // 1 reads an instance and 2 needs it: both come after the instances, 1 first.
        #expect(try ExportGraph.definitionOrder(dependencies: [[], [1], []], readsInstance: [true, true, false])
            == .init(beforeInstances: [3], afterInstances: [1, 2]))
        // A definition before the instances that needs one after them can never be placed.
        #expect(try ExportGraph.definitionOrder(dependencies: [[], [1], []], readsInstance: [true, false, false])
            == .init(unplaced: [2]))
        // A cycle, and everything that waits for it, is listed in declaration order.
        #expect(try ExportGraph.definitionOrder(dependencies: [[2], [1], [], [1]], readsInstance: [false, false, false, false])
            == .init(unplaced: [1, 2, 4]))
        #expect(try ExportGraph.definitionOrder(dependencies: [[1]], readsInstance: [false]) == .init(unplaced: [1]))
    }

    @Test("a compiled module accepts definitions declared before their dependencies and lists a cycle by name")
    func compiledModuleOrdersAndRejects() throws {
        _ = try TLASpec("Ordered") {
            FormalDefinition("Last", parameters: [], body: true, dependsOn: ["Middle"])
            FormalDefinition("First", parameters: [], body: true)
            FormalDefinition("Middle", parameters: [], body: true, dependsOn: ["First"])
            Invariant("Holds") { FormalCall(as: Bool.self, "Last") }
        }.compile()

        let cyclic = TLASpec("Cyclic") {
            FormalDefinition("Free", parameters: [], body: true)
            FormalDefinition("First", parameters: [], body: true, dependsOn: ["Second"])
            FormalDefinition("Second", parameters: [], body: true, dependsOn: ["First"])
            FormalDefinition("Waits", parameters: [], body: true, dependsOn: ["Second"])
        }
        do {
            _ = try cyclic.compile()
            Issue.record("Expected a cyclic declaration diagnostic")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .cyclicDirectModuleDependency)
            #expect(diagnostic.path == "definitions")
            #expect(diagnostic.actual == "First, Second, Waits")
        }
    }
}
