import SwiftTLA
import SwiftTLAMacros

/// Each member of `nodes` visits again and again; `visited` is each member's own flag.
@TLAModel
struct ScopedInvariantMachine {
    let nodes: Set<Int>

    private(set) var value: Int = 0
    @Control private(set) var visited: [Int: Bool]

    init(nodes: Set<Int>) {
        self.nodes = nodes
        visited = Dictionary(uniqueKeysWithValues: nodes.map { node in (node, false) })
    }

    @Process("visits", label: "Visits")
    private static func run(@In(\Self.nodes) member: Int) async throws {
        while true { try await visit(member) }
    }

    @TLAName("visit") @Step private mutating func visit(_ member: Int) {
        visited[member] = true
    }

    @Invariant var top: Bool { true }
    @Invariant var stable: Bool { value == 0 }
    @Invariant var unvisited: Bool { nodes.allSatisfy { member in !visited[member]! } }

    static func scenarios() throws -> [Machine.ValidationScenario] {
        [
            .run("all", label: "All", configuration: .init(nodes: [1, 2]), checking: [.stable, .top],
                 expectingViolations: [.unvisited]),
            .run("selected", label: "Selected", configuration: .init(nodes: [1, 2]), checking: [.stable, .top])
        ]
    }
}
