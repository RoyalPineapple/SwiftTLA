import Foundation
import SwiftTLAExport
@_spi(Checking) @testable import SwiftTLA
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

private func generatedNumbering(_ dag: NumberedDAG) throws -> Numbering {
    var machine = try ValueNumbering.makeMachine(
        configuration: .init(code: dag.code, children: dag.children, roots: dag.roots))
    let bound = machine.configuration.stepBound
    #expect(try machine.runToCompletion(maximumSteps: bound) < bound, "\(dag)")
    #expect(try machine.enabledActions() == [.Terminating])
    return Numbering(value: machine.value, counts: machine.counts, costs: machine.costs,
                     order: machine.order)
}

/// What a checked run found: nil when it exhausted the graph with no violation and the run always ends.
private func violation(_ dag: NumberedDAG) throws -> String? {
    let report = try CheckRequest<ValueNumbering>(
        "numbering", configuration: .init(code: dag.code, children: dag.children, roots: dag.roots),
        checking: Set(ValueNumbering.Property.allCases)).checkReport(maximumStates: 4_096)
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

struct ValueNumberingModelTests {
    @Test("the exact numbering step name takes precedence over the implicit field name")
    func exactNumberingActionName() throws {
        typealias Machine = ValueNumbering
        let fixture = testSourceFile("../../Sources/EngineModels/ValueNumbering.swift")
        let checked = try checkedModel(source: String(contentsOf: fixture, encoding: .utf8), declaration: "ValueNumbering", file: fixture.path)
        let exported = try checked.exported()
        let action = try #require(exported.identifiers.actions.first { $0.value == "numberNode" }).key.text
        let field = try #require(exported.identifiers.variables.first { $0.value == "number" }).key.text
        #expect(action == "number")
        #expect(field == "number2")

        var machine = try Machine.makeMachine(configuration: .init(code: [1], children: [[]], roots: [1]))
        let expected = FormalActionCall(name: "number", arguments: [])
        #expect(try machine.formalCall(for: .numberNode) == expected)
        // A step of the process is no input: nothing outside sends it, and a model holding this one cannot call it.
        #expect(Machine._inputNames["numberNode"] == nil)
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "numberNode is a step inside the model, not an input")) { try Machine._systemFormalCall(for: .numberNode) }

        for step in [Machine.Action.nextRoot, .startWalk, .descend, .leave, .numberNode] {
            #expect(try machine.enabledActions() == [step])
            try machine.step(step)
        }
        #expect(machine.number == 1)
        let projection = try machine.formalProjection(of: machine.snapshot)
        let token = try #require(TLAStateProjection.Token(validating: field))
        #expect(projection.value(for: token) == .int(1))
        let actionToken = try #require(TLAStateProjection.Token(validating: action))
        #expect(projection.value(for: actionToken) == nil)
    }

    @Test("a finished numbering cannot invent an unreachable visited node")
    func rejectsAnUnreachableVisit() throws {
        let configuration = ValueNumbering.Configuration(code: [1, 0], children: [[], []], roots: [1])
        var machine = try ValueNumbering.makeMachine(configuration: configuration)
        _ = try machine.runToCompletion(maximumSteps: configuration.stepBound)
        var wrongVisited = machine.visited
        wrongVisited[1] = true
        let corrupted = try machine.replacing(visited: wrongVisited)
        #expect(try corrupted.violatedInvariants(checking: [.finishedVisitsExactlyTheRootClosure], atLevel: 1)
            == [.finishedVisitsExactlyTheRootClosure])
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
        var machine = try ValueNumbering.makeMachine(configuration: configuration)
        _ = try machine.runToCompletion(maximumSteps: configuration.stepBound)
        let state = machine
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)

        var mispricedCosts = state.costs
        mispricedCosts[2] = 2
        let wrongCost = try state.replacing(costs: mispricedCosts)
        #expect(try wrongCost.violatedInvariants(checking: [.costsAreTheCostsOfTheKeys], atLevel: 1)
            == [.costsAreTheCostsOfTheKeys])

        var missingUseCounts = state.counts
        missingUseCounts[0] -= 1
        let wrongCount = try state.replacing(counts: missingUseCounts)
        #expect(try wrongCount.violatedInvariants(checking: [.finishedRunCountsEveryUse], atLevel: 1)
            == [.finishedRunCountsEveryUse])

        var mergedClasses = state.classes
        mergedClasses[[3]] = 1
        let wrongClasses = try state.replacing(classes: mergedClasses)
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

private extension ValueNumbering {
    func replacing(visited visitedValue: [Bool]? = nil, classes classesValue: [[Int]: Int]? = nil,
        counts countsValue: [Int]? = nil, costs costsValue: [Int]? = nil) throws -> Self {
        let altered = Self(count: count, code: code, offsets: offsets, targets: targets, roots: roots,
            visited: visitedValue ?? visited, value: value, frames: frames, cursors: cursors, admitted: admitted,
            classes: classesValue ?? classes, counts: countsValue ?? counts, costs: costsValue ?? costs,
            order: order, node: node, number: number, edge: edge)
        return try Self._machineForRefinement(altered, carrying: _swiftTLACarried, configuration: configuration)
    }
}
