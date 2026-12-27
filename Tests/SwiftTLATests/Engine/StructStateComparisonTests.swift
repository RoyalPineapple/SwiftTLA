@testable import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

/// Compare the composer's finite graphs against the expected state and labelled edge counts.
/// Print each export hash for comparison across compiler revisions.
struct StructStateComparisonTests {
    @Test("a small model, a model with outputs and the largest single engine model")
    func compare() throws {
        try row("PublicActionVerdict", try SwiftTLAEngineModels.PublicActionVerdict.Machine.makeMachine(), expect: (121, 240),
                model: { try $0._systemModel() }, successors: { try $0.successors() }, key: { AnyHashable($0.snapshot) })
        // Three states in a cycle, two promises: one strong, one weak.
        // The holder now supplies the graph and each group. Exercise all eight subsets of these same three states.
        var judge = SwiftTLAEngineModels.GroupJudge()
        judge.load(graph: .init(count: 3, offsets: [0, 1, 2, 3], targets: [2, 3, 1], initial: [1]),
                   fairness: .init(strong: [true, false], takes: [true, false, false, false, false, true],
                                   enabled: [true, true, false, true, true, false]))
        try measure("GroupJudge", judge, inputs: Set<Int>.all(subsetsOf: 1..<4).map { .judge(group: $0) },
                    expect: (1, 8))
        let driver = try ExplorationControlSelfCheck.Machine.makeMachine(configuration: .init(budget: 3))
        try row("ExplorationControlSelfCheck", driver, expect: (264, 381),
                model: { try $0._systemModel() }, successors: { try $0.successors() }, key: { AnyHashable($0.snapshot) })
    }

    /// Explores `start`'s model with the composer, over every input any reachable state of today's machine offers.
    private func row<Model: _LinkedComposable, Machine>(
        _ name: String, _ start: Machine, expect: (states: Int, edges: Int), model: (Machine) throws -> Model,
        successors: (Machine) throws -> [(action: Model._Input, machine: Machine)], key: (Machine) -> AnyHashable
    ) throws where Model._Input: Hashable {
        var seen: Set<AnyHashable> = [key(start)]
        var queue = [start]
        var inputs: Set<Model._Input> = []
        while let machine = queue.popLast() {
            for (action, next) in try successors(machine) {
                inputs.insert(action)
                if seen.insert(key(next)).inserted {
                    try #require(seen.count <= expect.states, "\(name) machine exceeded \(expect.states) states")
                    queue.append(next)
                }
            }
        }
        #expect(seen.count == expect.states)
        try measure(name, model(start), inputs: Array(inputs), expect: expect)
    }

    private func measure<Model: _LinkedComposable>(
        _ name: String, _ model: Model, inputs: [Model._Input], expect: (states: Int, edges: Int)
    ) throws {
        let ordered = inputs.sorted { "\($0)" < "\($1)" }
        let composition = try #require(LinkedComposition(composing: model, inputs: ordered))
        let explored = try composition.explore(maximumStates: expect.states)
        try #require(explored.states.count <= expect.states, "\(name) composer exceeded \(expect.states) states")
        let exports = explored.states.map { "\(composition.formal($0))" }.sorted().joined(separator: "\n")
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in exports.utf8 { hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
        print("""
            StructStateComparison \(name): \(explored.states.count) states, \(explored.edges.count) edges, \
            \(ordered.count) inputs, export hash \(String(hash, radix: 16))
            """)
        // Count each labelled move, including two actions that lead to the same state.
        #expect(explored.states.count == expect.states)
        #expect(explored.edges.count == expect.edges)
    }
}
