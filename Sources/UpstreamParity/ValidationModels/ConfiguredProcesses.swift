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

    // This scenario deliberately permits an infinite wait, so AllVisited has a counterexample.
    @Unfair @TLAName("visit") @Step private mutating func visit(_ member: Int) {
        selected.insert(member)
        visited[member] = true
    }

    @TLAName("Members") @Invariant var members: Bool { selected.isSubset(of: nodes) }
    @TLAName("Complete") @Reachable var complete: Bool { selected == nodes }
    @TLAName("AllVisited") @Temporal var allVisited: TemporalProperty { .eventually(selected == nodes) }
}

extension ConfiguredProcessMachine {
    package static func scenarios() throws -> [CheckRequest<Machine>] {
        let properties = Set(Machine.Property.allCases)
        return [
            .init("Empty", configuration: .init(nodes: []), checking: properties),
            .init("One", configuration: .init(nodes: [1]), checking: properties, expectingViolations: [.AllVisited]),
            .init("Three", configuration: .init(nodes: [1, 2, 3]), checking: properties, expectingViolations: [.AllVisited])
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

    @TLAName("Visits") @Process
    private static func visits(@In(\Self.nodes) member: Int) async throws {
        while true { try await visit(member) }
    }

    @TLAName("visit") @Step private mutating func visit(_ member: Int) { selected.insert(member) }

    @TLAName("AllVisited") @Temporal var allVisited: TemporalProperty { .eventually(selected == nodes) }
}

extension WeaklyFairConfiguredProcessMachine {
    package static func scenarios() throws -> [CheckRequest<Machine>] {
        [
            .init("Empty", configuration: .init(nodes: []), checking: [.AllVisited]),
            .init("One", configuration: .init(nodes: [1]), checking: [.AllVisited]),
            .init("Three", configuration: .init(nodes: [1, 2, 3]), checking: [.AllVisited]),
            .init("oneWithoutSpecificationFairness", label: "One without specification fairness",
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
}

extension StronglyFairConfiguredProcessMachine {
    package static func scenarios() throws -> [CheckRequest<Machine>] {
        [
            .init("Empty", configuration: .init(nodes: []), checking: [.AllVisited]),
            .init("One", configuration: .init(nodes: [1]), checking: [.AllVisited]),
            .init("Three", configuration: .init(nodes: [1, 2, 3]), checking: [.AllVisited]),
            .init("oneWithoutSpecificationFairness", label: "One without specification fairness",
                 configuration: .init(nodes: [1]), checking: [.AllVisited], expectingViolations: [.AllVisited], behavior: .initialAndNext)
        ]
    }
}
