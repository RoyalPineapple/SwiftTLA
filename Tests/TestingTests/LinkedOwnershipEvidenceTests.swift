@testable import CheckFixtures
@_spi(Checking) @testable import SwiftTLA
import SwiftTLATesting
import Testing

struct LinkedOwnershipEvidenceTests {
    @Test("An omitted producer, cloned stock, redirected reply or extra capacity is rejected")
    func changedRoutes() throws {
        typealias Machine = _CheckedSubject<SharedStock>
        let actual = SharedStock._SwiftTLASystem._links
        let declared = SystemLink(role: "inventory", producers: ["checkout.fromCheckout", "warehouse.fromWarehouse"],
                                  receives: true, handler: "dispatch", dropped: [], capacity: 2, operations: ["reserve", "remove"])
        #expect(actual == [declared])
        #expect(SharedStock._SwiftTLASystem.wires.compactMap(\.handlerName) == ["dispatch"])
        try Machine.validateRoutes([declared])
        var missing = declared
        missing.producers.removeLast()
        var wrong = declared
        wrong.handler = "fromCheckout"
        var excess = declared
        excess.capacity *= 2
        for routes in [[missing], [declared, declared], [wrong], [excess]] {
            #expect(throws: LinkedPlanError.self) { try Machine.validateRoutes(routes) }
        }
    }
}

extension LinkedOwnershipEvidenceTests {
    struct Edge: Hashable {
        let start: _CheckedSubject<ThreeLevels>
        let call: _CheckedSubject<ThreeLevels>.Action
        let end: _CheckedSubject<ThreeLevels>
    }

    @Test("Project full starts and every labeled transition with either or both tables installed")
    func levelCosts() throws {
        typealias Machine = _CheckedSubject<ThreeLevels>
        let starts = try Machine.initialMachines()
        let properties = Array(Machine.Property.allCases)
        let request = CheckRequest<Machine>("ThreeLevels", checking: Set(properties), deadlock: nil)
        let initial = starts.map(\.snapshot)
        let root = try #require(starts.first)
        let nodes = try root.topology(initial, selection: Set(properties.indices), prefix: "")
        guard case .exhausted(let full) = try request.checkReport(maximumStates: 500).outcome else {
            Issue.record("The concrete graph should close")
            return
        }
        for (leaf, parent, expected) in [(true, true, 6), (true, false, 10), (false, true, 6), (false, false, 16)] {
            var selected = nodes
            if !leaf { selected[0].children[0].reason = "independent leaf control" }
            if !parent { selected[0].reason = "independent parent control" }
            let plan = try LinkedSearch(selected)
            if parent { #expect(plan.roles.last?.states == (leaf ? 7 : 11)) }
            guard case .exhausted(let graph) = try request.checkReport(initial: starts, maximumStates: 500, plan: plan).outcome else {
                Issue.record("The projected graph should close")
                return
            }
            func project(_ input: ReachabilityGraph<Machine>) throws -> Set<Edge> {
                var result: Set<Edge> = []
                for (source, edges) in input.transitions {
                    for edge in edges {
                        result.insert(Edge(start: try plan.key(source), call: edge.action, end: try plan.key(edge.target)))
                    }
                }
                return result
            }
            #expect(graph.states.count == expected)
            #expect(try Set(full.initialStates.map(plan.key)) == Set(graph.initialStates.map(plan.key)))
            #expect(try Set(full.states.map(plan.key)) == Set(graph.states.map(plan.key)))
            #expect(try project(full) == project(graph))
        }
    }
}

extension LinkedOwnershipEvidenceTests {
    @Test("A missing member and a mismatched owner configuration identify the requested slot and type")
    func malformedStorage() throws {
        typealias Machine = _CheckedSubject<CountRelay>
        let relay = try Machine(configuredWith: .init())
        let parts = relay.models
        #expect(throws: ModelCompositionError.missingMember(index: 1, available: 1)) {
            try parts.model(1, as: _CheckedSubject<FiniteChime>.self)
        }
        let mismatch = ModelCompositionError.wrongType(site: "owner configuration", expected: String(reflecting: Int.self),
                                                    actual: String(reflecting: Machine.Configuration.self))
        #expect(throws: mismatch) { try parts._configuration(as: Int.self) }
    }

    @Test("A foreign child is rejected before it can invalidate the enclosing projection")
    func staleChild() throws {
        typealias Machine = _CheckedSubject<ThreeLevels>
        let root = try Machine(configuredWith: .init())
        let properties = Array(Machine.Property.allCases)
        let nodes = try root.topology([root.snapshot], selection: Set(properties.indices), prefix: "")
        let plan = try LinkedSearch(nodes)
        try #require(plan.roles.map(\.classes) == [3, 4])
        let parent = try #require(nodes.first)
        let leaf = try #require(parent.children.first)
        let relay = try root.snapshot.members[parent.index].machine(as: _CheckedSubject<CountRelay>.self)
        var replaced = relay
        var parts = replaced.snapshot.members
        parts[leaf.index] = SystemMemberState(try LastUnit(configuredWith: .init()))
        let mismatch = ModelCompositionError.wrongType(site: "chime", expected: String(reflecting: _CheckedSubject<FiniteChime>.self),
                                                    actual: String(reflecting: _CheckedSubject<LastUnit>.self))
        #expect(throws: mismatch) { try replaced.install(parts) }
        #expect(replaced.snapshot == relay.snapshot)
        #expect(try plan.key(root.snapshot) == root.snapshot)
    }
}
