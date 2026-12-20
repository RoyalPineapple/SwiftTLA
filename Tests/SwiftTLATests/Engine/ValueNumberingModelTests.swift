import Foundation
@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

/// A numbered DAG as the value-numbering model reads it: `code[n - 1]` and `children[n - 1]` belong to
/// node `n`; a zero code marks a node that gets no class.
private struct NumberedDAG: CustomStringConvertible {
    let code: [Int]
    let children: [[Int]]
    let roots: [Int]

    var description: String { "code \(code), children \(children), roots \(roots)" }
}

/// What a numbering found: each node's class (zero for none), the uses and cost of each class, and the
/// numbered nodes in the order they were numbered.
private struct Numbering: Equatable {
    let value: [Int]
    let counts: [Int]
    let costs: [Int]
    let order: [Int]
}

/// The first loop of the `ExpressionOutlining` initializer before the generated machine replaced it,
/// over node numbers instead of expression trees. Kept here only as the witness the machine is
/// compared with. Classes are numbered from one here; the hand-written code numbered them from zero.
private func handWrittenNumbering(_ dag: NumberedDAG) -> Numbering {
    var numbers: [[Int]: Int] = [:]
    var values: [Int: Int] = [:]
    var visited: Set<Int> = []
    var order: [Int] = []
    var costs: [Int] = []
    var counts: [Int] = []
    var pending = dag.roots.reversed().map { ($0, false) }
    while let (node, expanded) = pending.popLast() {
        if !expanded {
            if !visited.insert(node).inserted {
                if let number = values[node] { counts[number - 1] += 1 }
                continue
            }
            pending.append((node, true))
            pending.append(contentsOf: dag.children[node - 1].reversed().map { ($0, false) })
            continue
        }
        guard dag.code[node - 1] > 0 else { continue }
        let children = dag.children[node - 1].compactMap { values[$0] }
        guard children.count == dag.children[node - 1].count else { continue }
        let key = [dag.code[node - 1]] + children
        let number: Int
        if let existing = numbers[key] {
            number = existing
        } else {
            number = counts.count + 1
            numbers[key] = number
            counts.append(0)
            costs.append(children.reduce(children.isEmpty ? 0 : 1) { min(4, $0 + costs[$1 - 1]) })
        }
        values[node] = number
        order.append(node)
        counts[number - 1] += 1
    }
    return Numbering(value: dag.code.indices.map { values[$0 + 1] ?? 0 }, counts: counts, costs: costs, order: order)
}

/// The committed machine `ExpressionOutlining` runs, run to its end.
private func generatedNumbering(_ dag: NumberedDAG) throws -> Numbering {
    var machine = try ValueNumbering.Machine.makeMachine(
        configuration: .init(code: dag.code, children: dag.children, roots: dag.roots))
    let bound = machine.configuration.stepBound
    #expect(try machine.runToCompletion(maximumSteps: bound) < bound, "\(dag)")
    #expect(try machine.enabledActions() == [.Terminating])
    return Numbering(value: machine.state.value, counts: machine.state.counts, costs: machine.state.costs,
                     order: machine.state.order)
}

/// What a checked run found: nil when it exhausted the graph with no violation and the run always ends.
private func violation(_ dag: NumberedDAG) throws -> String? {
    let report = try ValueNumbering.Machine.ValidationScenario.run(
        "numbering", configuration: .init(code: dag.code, children: dag.children, roots: dag.roots),
        checking: Set(ValueNumbering.Machine.Property.allCases)).checkReport(maximumStates: 4_096)
    guard case .exhausted(let reached) = report.outcome else { return report.description }
    return reached.temporalResults[.terminates]?.status == .satisfied ? nil : "the run does not always end"
}

/// Every sequence of up to `length` elements of `members`.
private func sequences(of members: [Int], upTo length: Int) -> [[Int]] {
    var result: [[Int]] = [[]]
    var frontier: [[Int]] = [[]]
    for _ in 0..<length {
        frontier = frontier.flatMap { shorter in members.map { shorter + [$0] } }
        result += frontier
    }
    return result
}

/// Every DAG on `count` nodes in which each node has at most two children, each with a larger number,
/// and every code from zero to two, with `roots`.
private func smallDAGs(count: Int, roots: [Int]) -> [NumberedDAG] {
    let shapes = (0..<count).reduce([[[Int]]]([[]])) { partial, index in
        let options = sequences(of: Array(stride(from: index + 2, through: count, by: 1)), upTo: 2)
        return partial.flatMap { shape in options.map { shape + [$0] } }
    }
    let codes = (0..<count).reduce([[Int]]([[]])) { partial, _ in partial.flatMap { prefix in (0...2).map { prefix + [$0] } } }
    return shapes.flatMap { shape in codes.map { NumberedDAG(code: $0, children: shape, roots: roots) } }
}

/// A DAG on `count` nodes whose children have larger numbers, with repeated children and few codes, so
/// that many nodes share a class.
private func randomDAG(count: Int, using generator: inout SeededGenerator) -> NumberedDAG {
    let children = (0..<count).map { index -> [Int] in
        guard index + 2 <= count else { return [] }
        return (0..<Int.random(in: 0...3, using: &generator)).map { _ in Int.random(in: (index + 2)...count, using: &generator) }
    }
    let code = (0..<count).map { _ in Int.random(in: 0...3, using: &generator) }
    let roots = count == 0 ? [] : (0..<Int.random(in: 1...4, using: &generator)).map { _ in Int.random(in: 1...count, using: &generator) }
    return NumberedDAG(code: code, children: children, roots: roots)
}

/// The generated value numbering `ExpressionOutlining` runs agrees with the hand-written numbering it
/// replaced, and every reachable state of the model keeps its invariants on small DAGs.
struct ValueNumberingModelTests {
    @Test("a finished numbering cannot invent an unreachable visited node")
    func rejectsAnUnreachableVisit() throws {
        let configuration = ValueNumbering.Configuration(code: [1, 0], children: [[], []], roots: [1])
        var machine = try ValueNumbering.Machine.makeMachine(configuration: configuration)
        _ = try machine.runToCompletion(maximumSteps: configuration.stepBound)
        var wrong = machine.state
        wrong.visited[1] = true
        let corrupted = ValueNumbering.Machine._machineForRefinement(wrong, configuration: configuration)
        #expect(try corrupted.violatedInvariants(checking: [.finishedVisitsExactlyTheRootClosure], atLevel: 1)
            == [.finishedVisitsExactlyTheRootClosure])
    }

    @Test("the numbering is the hand-written one on every DAG of up to four nodes with at most two children each",
          arguments: 0...4)
    func agreesOnEverySmallDAG(count: Int) throws {
        for roots in count == 0 ? [[]] : [[1], [1, count, 1]] {
            for dag in smallDAGs(count: count, roots: roots) {
                #expect(try generatedNumbering(dag) == handWrittenNumbering(dag), "\(dag)")
            }
        }
    }

    @Test("the numbering is the hand-written one on seeded random DAGs")
    func agreesOnRandomDAGs() throws {
        var generator = SeededGenerator(state: 0x7A1E_0B0B)
        for _ in 0..<500 {
            let dag = randomDAG(count: Int.random(in: 0...40, using: &generator), using: &generator)
            #expect(try generatedNumbering(dag) == handWrittenNumbering(dag), "\(dag)")
        }
    }

    @Test("equal keys share a class, a revisit adds a use, and a class's cost is capped at four")
    func sharesAndPricesClasses() throws {
        // 1 = 2 + 3, and 2 and 3 are both 4 + 4, so they share a class; 4 is a leaf with its own code.
        // Each read of 4 after the first, and the second root, adds a use.
        let dag = NumberedDAG(code: [1, 1, 1, 2], children: [[2, 3], [4, 4], [4, 4], []], roots: [1, 2])
        let numbering = try generatedNumbering(dag)
        #expect(numbering.value == [3, 2, 2, 1])
        #expect(numbering.counts == [4, 3, 1])
        #expect(numbering.costs == [0, 1, 3])
        #expect(numbering.order == [4, 2, 3, 1])
        #expect(numbering == handWrittenNumbering(dag))
    }

    @Test("a check of every DAG of up to three nodes finds no violation and every run ends", arguments: 0...3)
    func checksEverySmallDAG(count: Int) throws {
        for dag in smallDAGs(count: count, roots: count == 0 ? [] : [1]) {
            let defect = try violation(dag)
            #expect(defect == nil, "\(dag): \(defect ?? "")")
        }
    }

    @Test("class claims reject a mispriced class, missing use and merged keys")
    func rejectsCorruptedNumbering() throws {
        let configuration = ValueNumbering.Configuration(code: [1, 2, 3], children: [[2, 3], [], []], roots: [1, 2])
        var machine = try ValueNumbering.Machine.makeMachine(configuration: configuration)
        _ = try machine.runToCompletion(maximumSteps: configuration.stepBound)
        let state = machine.state
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)

        var mispriced = state
        mispriced.costs[2] = 2
        let wrongCost = ValueNumbering.Machine._machineForRefinement(mispriced, configuration: configuration)
        #expect(try wrongCost.violatedInvariants(checking: [.costsAreTheCostsOfTheKeys], atLevel: 1)
            == [.costsAreTheCostsOfTheKeys])

        var missingUse = state
        missingUse.counts[0] -= 1
        let wrongCount = ValueNumbering.Machine._machineForRefinement(missingUse, configuration: configuration)
        #expect(try wrongCount.violatedInvariants(checking: [.finishedRunCountsEveryUse], atLevel: 1)
            == [.finishedRunCountsEveryUse])

        var merged = state
        merged.classes[[3]] = 1
        let wrongClasses = ValueNumbering.Machine._machineForRefinement(merged, configuration: configuration)
        #expect(try wrongClasses.violatedInvariants(checking: [.classesHaveDistinctKeys], atLevel: 1)
            == [.classesHaveDistinctKeys])
    }

    @Test("on a cycle the run ends and no node on the cycle gets a class")
    func endsOnACycle() throws {
        let dag = NumberedDAG(code: [1, 1, 1], children: [[2], [1], []], roots: [1, 3])
        #expect(try violation(dag) == nil)
        #expect(try generatedNumbering(dag).value == [0, 0, 1])
    }
}
