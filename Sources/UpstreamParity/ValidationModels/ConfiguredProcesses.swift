import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct ConfiguredProcessMachine {
    @TLADomain(Set<Set<Int>>([Set<Int>([]), Set<Int>([1]), Set<Int>([1, 2, 3])])) package let nodes: Set<Int>

    package var selected: Set<Int>
    @Control var visited: [Int: Bool]

    init(nodes: Set<Int>) {
        self.nodes = nodes
        selected = Set<Int>()
        visited = Dictionary(uniqueKeysWithValues: nodes.map { node in (node, false) })
    }

    @Process("Visits")
    static func visits(@In(\Self.nodes) member: Int) async throws {
        try await visit(member)
    }

    @TLAName("visit") mutating func visit(_ member: Int) {
        selected.insert(member)
        visited[member] = true
    }

    @Invariant("Members") var members: Bool { selected.isSubset(of: nodes) }
    @Reachable("Complete") var complete: Bool { selected == nodes }
    @Temporal("AllVisited") var allVisited: TemporalProperty { .eventually(selected == nodes) }

    package static func scenarios() throws -> [Machine.ValidationScenario] {
        let properties = Set(Machine.Property.allCases)
        return [
            .run("Empty", configuration: try .init(nodes: []), checking: properties),
            .run("One", configuration: try .init(nodes: [1]), checking: properties, expectingViolations: [.AllVisited]),
            .run("Three", configuration: try .init(nodes: [1, 2, 3]), checking: properties, expectingViolations: [.AllVisited])
        ]
    }
}

@TLAModel
package struct WeaklyFairConfiguredProcessMachine {
    @TLADomain(Set<Set<Int>>([Set<Int>([]), Set<Int>([1]), Set<Int>([1, 2, 3])])) package let nodes: Set<Int>
    package var selected: Set<Int>

    init(nodes: Set<Int>) {
        self.nodes = nodes
        selected = Set<Int>()
    }

    @Process("Visits")
    static func visits(@In(\Self.nodes) member: Int) async throws {
        while true { try await visit(member) }
    }

    @TLAName("visit") mutating func visit(_ member: Int) { selected.insert(member) }

    @Fairness var fairVisits: FairnessRule<Action> { .weakForEachProcess(excluding: []) }
    @Temporal("AllVisited") var allVisited: TemporalProperty { .eventually(selected == nodes) }

    package static func scenarios() throws -> [Machine.ValidationScenario] {
        [
            .run("Empty", configuration: try .init(nodes: []), checking: [.AllVisited]),
            .run("One", configuration: try .init(nodes: [1]), checking: [.AllVisited]),
            .run("Three", configuration: try .init(nodes: [1, 2, 3]), checking: [.AllVisited]),
            .run("oneWithoutSpecificationFairness", label: "One without specification fairness",
                 configuration: try .init(nodes: [1]), checking: [.AllVisited], expectingViolations: [.AllVisited], behavior: .initialAndNext)
        ]
    }
}

@TLAModel
package struct StronglyFairConfiguredProcessMachine {
    @TLADomain(Set<Set<Int>>([Set<Int>([]), Set<Int>([1]), Set<Int>([1, 2, 3])])) package let nodes: Set<Int>
    package var selected: Set<Int>

    init(nodes: Set<Int>) {
        self.nodes = nodes
        selected = Set<Int>()
    }

    @Process("Visits")
    static func visits(@In(\Self.nodes) member: Int) async throws {
        while true { try await visit(member) }
    }

    @TLAName("visit") mutating func visit(_ member: Int) { selected.insert(member) }

    @Fairness var fairVisits: FairnessRule<Action> { .strongForEachProcess(excluding: []) }
    @Temporal("AllVisited") var allVisited: TemporalProperty { .eventually(selected == nodes) }

    package static func scenarios() throws -> [Machine.ValidationScenario] {
        [
            .run("Empty", configuration: try .init(nodes: []), checking: [.AllVisited]),
            .run("One", configuration: try .init(nodes: [1]), checking: [.AllVisited]),
            .run("Three", configuration: try .init(nodes: [1, 2, 3]), checking: [.AllVisited]),
            .run("oneWithoutSpecificationFairness", label: "One without specification fairness",
                 configuration: try .init(nodes: [1]), checking: [.AllVisited], expectingViolations: [.AllVisited], behavior: .initialAndNext)
        ]
    }
}
