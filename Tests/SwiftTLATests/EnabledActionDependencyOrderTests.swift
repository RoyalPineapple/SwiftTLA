import Foundation
@testable import SwiftTLA
import SwiftTLACompilerSupport
import Testing

/// The ordering of actions by their ENABLED reads that `CompiledLowerer.orderedEnabledActions` ran
/// before the generated machines replaced it, over action numbers. Kept here only as the witness the
/// machines are compared with. It returns nil when the actions cannot be ordered, and otherwise the
/// order and the transitive ENABLED reads of each action.
private func handWrittenEnabledOrder(_ dependencies: [[Int]]) -> (order: [Int], transitive: [Set<Int>])? {
    let dependencies = dependencies.map(Set.init)
    var remaining = Array(dependencies.indices)
    var resolved: Set<Int> = []
    var ordered: [Int] = []
    var transitive: [Int: Set<Int>] = [:]
    while !remaining.isEmpty {
        guard let position = remaining.firstIndex(where: { dependencies[$0].isSubset(of: resolved) }) else {
            return nil
        }
        let index = remaining.remove(at: position)
        transitive[index + 1] = dependencies[index].reduce(into: dependencies[index]) {
            $0.formUnion(transitive[$1] ?? [])
        }
        ordered.append(index + 1)
        resolved.insert(index + 1)
    }
    return (ordered, dependencies.indices.map { transitive[$0 + 1] ?? [] })
}

/// The same answer from the committed machines, run the way the lowerer runs them: `DependencyOrder`
/// for the order, then `ReachableClosure` from each action's own reads for its transitive reads.
private func generatedEnabledOrder(_ dependencies: [[Int]]) throws -> (order: [Int], transitive: [Set<Int>])? {
    var order = try DependencyOrder.Machine.makeMachine(configuration: .init(dependencies: dependencies))
    let bound = order.configuration.stepBound
    #expect(try order.runToCompletion(maximumSteps: bound) < bound, "\(dependencies)")
    guard order.state.cycle.isEmpty else {
        #expect(order.state.order.count < dependencies.count)
        return nil
    }
    let transitive = try dependencies.indices.map { index in
        var closure = try ReachableClosure.Machine.makeMachine(
            configuration: .init(successors: dependencies, seeds: dependencies[index]))
        let bound = closure.configuration.stepBound
        #expect(try closure.runToCompletion(maximumSteps: bound) < bound, "\(dependencies)")
        return Set(dependencies.indices.filter { closure.state.reached[$0] }.map { $0 + 1 })
    }
    return (order.state.order, transitive)
}

private func agree(_ dependencies: [[Int]]) throws -> Bool {
    let generated = try generatedEnabledOrder(dependencies)
    let witness = handWrittenEnabledOrder(dependencies)
    return generated?.order == witness?.order && generated?.transitive == witness?.transitive
}

/// The lowerer orders actions so that each comes after the actions its ENABLED tests read, closes those
/// reads, and rejects a cycle with the text it always gave; the generated machines it runs agree with the
/// hand-written ordering they replaced.
struct EnabledActionDependencyOrderTests {
    @Test("the order and the transitive reads are the hand-written ones on every graph of up to four actions",
          arguments: 0...4)
    func agreesOnEverySmallGraph(count: Int) throws {
        for graph in NumberedDependencies.all(count: count) {
            #expect(try agree(graph), "\(graph)")
        }
    }

    @Test("the order and the transitive reads are the hand-written ones on seeded random graphs")
    func agreesOnRandomGraphs() throws {
        var generator = SeededGenerator(state: 0xE7AB_1ED0)
        for round in 0..<300 {
            let count = Int.random(in: 0...30, using: &generator)
            let graph = NumberedDependencies.random(count: count, density: Int.random(in: 0...3, using: &generator),
                                                    acyclic: round % 3 != 0, using: &generator)
            #expect(try agree(graph), "\(graph)")
        }
    }

    @Test("a compiled model orders its actions by ENABLED reads and closes them")
    func compiledModelOrdersAndCloses() throws {
        let spec = canonicalTestSpec(variables: [("value", .value(.int(0)))], actions: [
            ("first", .guard_(.enabledAction("second")), []),
            ("second", .guard_(.enabledAction("third")), []),
            ("third", .guard_(.value(.bool(true))), [])
        ])
        let behavior = try spec.compile().semantics.behavior
        #expect(behavior.enabledActionIndices == [2, 1, 0])
        let ids = behavior.actions.map(\.id)
        #expect(behavior.enabledActionDependencies == [ids[0]: [ids[1], ids[2]], ids[1]: [ids[2]], ids[2]: []])
    }

    @Test("a cycle names every action that cannot be ordered, in declaration order")
    func cycleNamesTheUnorderedActions() throws {
        let spec = canonicalTestSpec(variables: [("value", .value(.int(0)))], actions: [
            ("free", .guard_(.value(.bool(true))), []),
            ("waits", .guard_(.enabledAction("loopB")), []),
            ("loopA", .guard_(.enabledAction("loopB")), []),
            ("loopB", .guard_(.enabledAction("loopA")), [])
        ])
        do {
            _ = try spec.compile()
            Issue.record("Expected a cyclic ENABLED diagnostic")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .cyclicActionEnabledness)
            #expect(diagnostic.path == "actions")
            #expect(diagnostic.actual == "unresolved ENABLED dependencies among actions waits, loopA, loopB")
        }
    }
}
