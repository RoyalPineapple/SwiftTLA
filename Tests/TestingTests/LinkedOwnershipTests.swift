@testable import SwiftTLA
import SwiftTLATesting
import Testing

struct LinkedOwnershipTests {
    @Test("An ordinary check contracts both boundaries and replays all five actions")
    func threeLevels() async throws {
        let report = try await #check(ThreeLevels.self)
        let full = try await #check(ThreeLevels.self, maximumStates: 100)
        let roles = try #require(report.linkedRoles)
        #expect(roles.map(\.name) == ["relay.chime", "relay"])
        #expect(roles.map(\.states) == [5, 7])
        #expect(roles.map(\.classes) == [3, 4])
        #expect(roles.last?.dependencies == ["relay.chime"])
        #expect(report.exploredKeys == 6)
        #expect(full.distinctStates == 16)
        #expect(report.claims == full.claims)
        #expect(report.replayedLinkedWitnesses == true)
        let witness = try #require(report.witnesses["replied"])
        #expect(witness.steps.count == 6)
        #expect(witness == full.witnesses["replied"])
        #expect(witness.steps.compactMap { $0.turn?.events.delivered.first?.sender } == ["self", "relay", "relay.chime", "relay"])
    }

    @Test("Checkout and Warehouse share exactly one FIFO and one stock position")
    func shared() async throws {
        let report = try await #check(SharedStock.self)
        let full = try await #check(SharedStock.self, maximumStates: 500)
        let roles = try #require(report.linkedRoles)
        #expect(roles.map(\.name) == ["inventory"])
        #expect(roles.first?.producers == ["checkout.fromCheckout", "warehouse.fromWarehouse"])
        #expect(roles.first?.handler == "dispatch")
        #expect(roles.first?.classes == 2)
        #expect(roles.first?.states == 3)
        #expect(SharedStock.Machine.capacities == [2, 2])
        #expect(report.replayedLinkedWitnesses == true)
        #expect(report.claims == full.claims)
        #expect(report.claims["oneUnit"] == .held)
        #expect(try #require(report.exploredKeys) < #require(full.distinctStates))
        for (name, first, second) in [("sold", "reserved", "removed"), ("damaged", "removed", "reserved")] {
            let witness = try #require(report.witnesses[name])
            #expect(witness == full.witnesses[name])
            #expect(witness.steps.count == 7)
            let replies = witness.steps.flatMap { $0.turn?.events.delivered ?? [] }.filter { $0.sender == "inventory" }
            #expect(replies.map(\.effect) == [first, second])
            #expect(replies.map(\.arguments) == [[.int(1)], [.int(2)]])
        }
    }

    @Test("Two declarations keep independent positions and queue pairs")
    func separate() async throws {
        let report = try await #check(SeparateStock.self)
        let full = try await #check(SeparateStock.self, maximumStates: 500)
        #expect(report.linkedRoles?.map(\.name) == ["first", "second"])
        #expect(report.linkedRoles?.map(\.classes) == [2, 2])
        #expect(SeparateStock.Machine.capacities == [1, 1, 1, 1])
        #expect(report.claims == full.claims)
        #expect(report.claims["both"] == .reached)
        #expect(report.replayedLinkedWitnesses == true)
        #expect(report.witnesses["both"] == full.witnesses["both"])
    }

    @Test("Two live IDs consult the same immutable table and both can grant stock")
    func addressed() async throws {
        let report = try await #check(AddressedStock.self, copies: [\.$stock: 2])
        let full = try await #check(AddressedStock.self, copies: [\.$stock: 2], maximumStates: 500)
        #expect(report.linkedRoles?.map(\.classes) == [2])
        #expect(report.copies == ["stock": 2])
        #expect(report.claims == full.claims)
        #expect(report.claims["both"] == .reached)
        #expect(report.replayedLinkedWitnesses == true)
        #expect(report.witnesses["both"] == full.witnesses["both"])
    }

    @Test("An omitted producer, cloned stock, redirected reply or extra capacity is rejected")
    func changedRoutes() throws {
        typealias Machine = SharedStock.Machine
        let actual = SharedStock._SwiftTLASystem._links
        let declared = SystemLink(role: "inventory", producers: ["checkout.fromCheckout", "warehouse.fromWarehouse"],
                                  receives: true, handler: "dispatch", dropped: [], capacity: 2)
        #expect(actual == [declared])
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

extension LinkedOwnershipTests {
    struct Edge: Hashable {
        let start: SystemSnapshot
        let call: ThreeLevels.Machine.Action
        let end: SystemSnapshot
    }

    @Test("Project full starts and every labeled transition with either or both tables installed")
    func levelCosts() throws {
        typealias Machine = ThreeLevels.Machine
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

extension LinkedOwnershipTests {
    @Test("The owner explores the retry cycle alongside an independent reduced leaf")
    func cycle() async throws {
        let report = try await #check(RetryAndCount.self, claims: \.counted, \.oneRequest)
        let full = try await #check(RetryAndCount.self, claims: \.counted, \.oneRequest, maximumStates: 500)
        #expect(report.linkedRoles?.last?.name == "counter")
        #expect(report.linkedRoles?.last?.classes == 3)
        #expect(report.claims == full.claims)
        #expect(report.witnesses["counted"] == full.witnesses["counted"])
        #expect(report.replayedLinkedWitnesses == true)
        let keys = try #require(report.exploredKeys)
        let states = try #require(full.distinctStates)
        #expect(keys < states)
    }
}
