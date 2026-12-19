import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct ConfiguredProcessMachine {
    package let nodes: Set<Int>

    private(set) package var selected: Set<Int>
    private(set) var visited: [Int: Bool]

    init(nodes: Set<Int>) {
        self.nodes = nodes
        selected = Set<Int>()
        visited = Dictionary(uniqueKeysWithValues: nodes.map { node in (node, false) })
    }

    @TLAName("Visits") @Process
    private static func visits(@In(\Self.nodes) member: Int) async throws {
        try await visit(member)
    }

    @TLAName("visit") @Step private mutating func visit(_ member: Int) {
        selected.insert(member)
        visited[member] = true
    }

    @TLAName("Members") @Invariant var members: Bool { selected.isSubset(of: nodes) }
    @TLAName("Complete") @Reachable var complete: Bool { selected == nodes }
    @TLAName("AllVisited") @Temporal var allVisited: TemporalProperty { .eventually(selected == nodes) }

    package static func scenarios() throws -> [Machine.ValidationScenario] {
        let properties = Set(Machine.Property.allCases)
        return [
            .run("Empty", configuration: .init(nodes: []), checking: properties),
            .run("One", configuration: .init(nodes: [1]), checking: properties, expectingViolations: [.AllVisited]),
            .run("Three", configuration: .init(nodes: [1, 2, 3]), checking: properties, expectingViolations: [.AllVisited])
        ]
    }
}

@TLAModel
package struct WeaklyFairConfiguredProcessMachine {
    package let nodes: Set<Int>
    private(set) package var selected: Set<Int>

    init(nodes: Set<Int>) {
        self.nodes = nodes
        selected = Set<Int>()
    }

    @Fair @TLAName("Visits") @Process
    private static func visits(@In(\Self.nodes) member: Int) async throws {
        while true { try await visit(member) }
    }

    @TLAName("visit") @Step private mutating func visit(_ member: Int) { selected.insert(member) }

    @TLAName("AllVisited") @Temporal var allVisited: TemporalProperty { .eventually(selected == nodes) }

    package static func scenarios() throws -> [Machine.ValidationScenario] {
        [
            .run("Empty", configuration: .init(nodes: []), checking: [.AllVisited]),
            .run("One", configuration: .init(nodes: [1]), checking: [.AllVisited]),
            .run("Three", configuration: .init(nodes: [1, 2, 3]), checking: [.AllVisited]),
            .run("oneWithoutSpecificationFairness", label: "One without specification fairness",
                 configuration: .init(nodes: [1]), checking: [.AllVisited], expectingViolations: [.AllVisited], behavior: .initialAndNext)
        ]
    }
}

@TLAModel
package struct StronglyFairConfiguredProcessMachine {
    package let nodes: Set<Int>
    private(set) package var selected: Set<Int>

    init(nodes: Set<Int>) {
        self.nodes = nodes
        selected = Set<Int>()
    }

    @Fair(.strong) @TLAName("Visits") @Process
    private static func visits(@In(\Self.nodes) member: Int) async throws {
        while true { try await visit(member) }
    }

    @TLAName("visit") @Step private mutating func visit(_ member: Int) { selected.insert(member) }

    @TLAName("AllVisited") @Temporal var allVisited: TemporalProperty { .eventually(selected == nodes) }

    package static func scenarios() throws -> [Machine.ValidationScenario] {
        [
            .run("Empty", configuration: .init(nodes: []), checking: [.AllVisited]),
            .run("One", configuration: .init(nodes: [1]), checking: [.AllVisited]),
            .run("Three", configuration: .init(nodes: [1, 2, 3]), checking: [.AllVisited]),
            .run("oneWithoutSpecificationFairness", label: "One without specification fairness",
                 configuration: .init(nodes: [1]), checking: [.AllVisited], expectingViolations: [.AllVisited], behavior: .initialAndNext)
        ]
    }
}
