import Foundation
@testable import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

/// The composer's states, edges and export of three engine models, and the time to explore them, printed so two heads
/// can be compared: one where the key and the export are read from a machine built from the author's struct, and one
/// where they are read from the struct. The two must print the same states, edges and export hash.
struct StructStateComparisonTests {
    @Test("a small model, a model with outputs and the largest single engine model")
    func compare() throws {
        try row("PublicActionVerdict", try SwiftTLAEngineModels.PublicActionVerdict.Machine.makeMachine(), runs: 2_000, expect: (121, 240),
                model: { try $0._systemModel() }, successors: { try $0.successors() }, key: { AnyHashable($0.snapshot) })
        // Three states in a cycle, two promises: one strong, one weak.
        let judge = SwiftTLAEngineModels.GroupJudge.Configuration(
            nodeCount: 3, offsets: [0, 1, 2, 3], targets: [2, 3, 1], conditionCount: 2, strong: [true, false],
            takes: [true, false, false, false, false, true], enabled: [true, true, false, true, true, false])
        try row("GroupJudge", try SwiftTLAEngineModels.GroupJudge.Machine.makeMachine(configuration: judge), runs: 2_000, expect: (1, 8),
                model: { try $0._systemModel() }, successors: { try $0.successors() }, key: { AnyHashable($0.snapshot) })
        try row("ExplorationControl", try SwiftTLAEngineModels.ExplorationControl.Machine.makeMachine(configuration: SwiftTLAEngineModels.ExplorationControl.Configuration(budget: 3)), runs: 20,
                expect: (245, 298),
                model: { try $0._systemModel() }, successors: { try $0.successors() }, key: { AnyHashable($0.snapshot) })
    }

    /// Explores `start`'s model with the composer, over every input any reachable state of today's machine offers.
    private func row<Model: _LinkedComposable, Machine>(
        _ name: String, _ start: Machine, runs: Int, expect: (states: Int, edges: Int), model: (Machine) throws -> Model,
        successors: (Machine) throws -> [(action: Model._Input, machine: Machine)], key: (Machine) -> AnyHashable
    ) throws where Model._Input: Hashable {
        var seen: Set<AnyHashable> = [key(start)]
        var queue = [start]
        var inputs: Set<Model._Input> = []
        while let machine = queue.popLast() {
            for (action, next) in try successors(machine) {
                inputs.insert(action)
                if seen.insert(key(next)).inserted { queue.append(next) }
            }
        }
        let ordered = inputs.sorted { "\($0)" < "\($1)" }
        let composition = try #require(LinkedComposition(composing: try model(start), inputs: ordered))
        let explored = composition.explore()
        let exports = explored.states.map { "\(composition.formal($0))" }.sorted().joined(separator: "\n")
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in exports.utf8 { hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
        let clock = ContinuousClock()
        var total = 0
        let elapsed = clock.measure {
            for _ in 0..<runs { total += composition.explore().states.count }
        }
        print("""
            StructStateComparison \(name): \(explored.states.count) states, \(explored.edges.count) edges, \
            \(ordered.count) inputs, export hash \(String(hash, radix: 16)), \(runs) explorations in \(elapsed)
            """)
        // Today's checker's machine and the struct agree on these, measured on both sides on 25 Dec.
        #expect(explored.states.count == expect.states)
        #expect(explored.edges.count == expect.edges)
        #expect(total == runs * explored.states.count)
    }
}
