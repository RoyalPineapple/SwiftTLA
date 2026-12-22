import SwiftTLA
import SwiftTLAMacros

/// Each member of `nodes` visits again and again; `visited` is each member's own flag.
@TLAModel
struct ScopedInvariantMachine {
    let nodes: Set<Int>

    private(set) var value: Int = 0
    private(set) var visited: [Int: Bool]

    init(nodes: Set<Int>) {
        self.nodes = nodes
        visited = Dictionary(uniqueKeysWithValues: nodes.map { node in (node, false) })
    }

    @TLAName("visits") @Process
    private static func run(@In(\Self.nodes) member: Int) async throws {
        while true { try await visit(member) }
    }

    @TLAName("visit") @Step private mutating func visit(_ member: Int) {
        visited[member] = true
    }

    @Invariant var top: Bool { true }
    @Invariant var stable: Bool { value == 0 }
    @Invariant var unvisited: Bool { nodes.allSatisfy { member in !visited[member]! } }
}

extension ScopedInvariantMachine {
    static func scenarios() throws -> [CheckRequest<Machine>] {
        [
            .init("all", label: "All", configuration: .init(nodes: [1, 2]), checking: [.stable, .top],
                 expectingViolations: [.unvisited]),
            .init("selected", label: "Selected", configuration: .init(nodes: [1, 2]), checking: [.stable, .top])
        ]
    }
}
