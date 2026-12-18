import SwiftTLA
import SwiftTLAMacros

/// One process adopts the configured nodes once; afterwards it waits forever, so each scenario deadlocks.
@TLAModel
struct SetConfiguredMachine {
    @TLADomain(Set<Set<Int>>([Set<Int>([1]), Set<Int>([1, 2, 3])])) let nodes: Set<Int>
    @TLADomain(from: \Self.nodes, { nodes in IntRange(1, through: nodes.cardinality) }) let quorum: Int

    private(set) var selected: Set<Int> = []

    @Process("selection", label: "Selection")
    private static func run() async throws {
        while true { try await adopt() }
    }

    private mutating func adopt() throws {
        try require(selected.isEmpty)
        selected = nodes
    }

    @TLAName("Members") @Invariant var members: Bool { selected.isSubset(of: nodes) }
    @TLAName("Quorum") @Reachable var quorumReached: Bool { selected.count >= quorum }

    static func scenarios() throws -> [Machine.ValidationScenario] {
        let properties = Set(Machine.Property.allCases)
        return [
            .run("oneNode", label: "One node", configuration: try .init(nodes: [1], quorum: 1),
                 checking: properties, deadlock: .violated),
            .run("threeNodes", label: "Three nodes", configuration: try .init(nodes: [1, 2, 3], quorum: 2),
                 checking: properties, deadlock: .violated)
        ]
    }
}

struct CollidingSetMember: TLAValueType, Hashable {
    let id: Int
    static var defaultValue: Self { .init(id: 0) }
    var tlaValue: TLAValue { .int(0) }
    init(id: Int) { self.id = id }
    init?(formalValue: TLAValue) { self.id = 0 }
}
