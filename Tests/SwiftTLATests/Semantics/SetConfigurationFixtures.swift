import SwiftTLA
import SwiftTLAMacros

/// One process adopts the configured nodes once; afterwards it waits forever, so each scenario deadlocks.
@TLAModel
struct SetConfiguredMachine {
    @In(Set<Set<Int>>([Set<Int>([1]), Set<Int>([1, 2, 3])])) let nodes: Set<Int>
    let quorum: Int

    private(set) var selected: Set<Int> = []

    @TLAName("selection") @Process
    private static func run() async throws {
        while true { try await adopt() }
    }

    @Step private mutating func adopt() throws {
        try #when(selected.isEmpty)
        selected = nodes
    }

    @TLAName("Members") @Invariant var members: Bool { selected.isSubset(of: nodes) }
    @TLAName("Quorum") @Reachable var quorumReached: Bool { selected.count >= quorum }
}

extension SetConfiguredMachine {
    static func scenarios() throws -> [CheckRequest<Machine>] {
        let properties = Set(Machine.Property.allCases)
        return [
            .init("oneNode", label: "One node", configuration: try .init(nodes: [1], quorum: 1),
                 checking: properties, deadlock: .violated),
            .init("threeNodes", label: "Three nodes", configuration: try .init(nodes: [1, 2, 3], quorum: 2),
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
