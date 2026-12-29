@testable import CheckFixtures
@testable import SwiftTLA
import SwiftTLATesting
import Testing

struct LinkedAliasTests {
    private func checkPhysicalTurns(_ turns: [RecordedTurn], path: [String]) throws {
        let committed = turns.filter { $0.call != nil }
        try #require(committed.count == 7)
        #expect(committed.map { $0.events.queued.count } == [1, 1, 0, 1, 1, 0, 0])
        #expect(committed.map { $0.events.delivered.count } == [0, 1, 1, 0, 1, 1, 0])
        #expect(committed.map { $0.events.pending.count } == [1, 1, 0, 1, 1, 0, 0])
        let queued = committed.flatMap(\.events.queued)
        let delivered = committed.flatMap(\.events.delivered)
        #expect(queued == delivered)
        let caller = path.joined(separator: ".")
        #expect(delivered.map(\.sender) == [caller, "inventory", caller, "inventory"])
        #expect(delivered.map(\.receiver) == ["inventory", caller, "inventory", caller])
        #expect(delivered.map(\.effect) == ["Reserve", "_return_Reserve", "Reserve", "_return_Reserve"])
        // The report names the call as the author wrote it, not by its @TLAName.
        #expect(delivered.map(\.text) == ["reserve", "reserve returned true", "reserve", "reserve returned false"])
        #expect(delivered.map(\.arguments) == [[], [.bool(true)], [], [.bool(false)]])
        let addresses = delivered.compactMap(\.address)
        try #require(addresses.count == 4)
        #expect(addresses[0] == addresses[1])
        #expect(addresses[2] == addresses[3])
        #expect(addresses[0] != addresses[2])
        for (index, address) in addresses.enumerated() {
            let requirement = index < 2 ? "secondary" : "primary"
            #expect(address.process == "buy")
            #expect(address.service == requirement)
            #expect(address.operation == "Reserve")
            #expect(address.site == index / 2)
            #expect(address.hops.map(\.role) == path)
            #expect(address.hops.map(\.requirement) == Array(repeating: requirement, count: path.count))
            #expect(address.family == nil && address.copy == nil && !address.retired)
        }
    }

    @Test("Two required aliases share one inventory but preserve exact call routes")
    func directAliases() async throws {
        let report = try await #check(DirectAliasOwner.self)
        #expect(report.claims["noDoubleAllocation"] == .held)
        #expect(report.claims["completed"] == .reached)
        #expect(DirectAliasOwner.Interleaving.capacities == [1, 1])
        let witness = try #require(report.witnesses["completed"])
        let turns = witness.steps.compactMap(\.turn)
        try checkPhysicalTurns(turns, path: ["buyer"])
        let delivered = turns.flatMap(\.events.delivered).filter { $0.sender == "inventory" }
        let addresses = delivered.compactMap(\.address)
        #expect(delivered.map(\.arguments) == [[.bool(true)], [.bool(false)]])
        #expect(addresses.map(\.operation) == ["Reserve", "Reserve"])
        #expect(addresses.map { $0.hops.map(\.role) } == [["buyer"], ["buyer"]])
        #expect(addresses.map { $0.hops.map(\.requirement) } == [["secondary"], ["primary"]])

        let machine = try DirectAliasOwner.Interleaving.makeMachine()
        let property = try #require(DirectAliasOwner.Interleaving.Property.allCases.first {
            DirectAliasOwner.Interleaving.formalPropertyNames[$0] == "completed"
        })
        try type(of: machine).verify(initial: [machine], property: property, turns: turns)
        var tampered = turns
        let index = try #require(tampered.firstIndex { $0.events.delivered.first?.sender == "inventory" })
        let original = tampered[index]
        var events = original.events
        let hop = try #require(events.delivered[0].address?.hops.first)
        events.delivered[0].address?.hops[0] = .init(role: hop.role, requirement: "primary", copy: hop.copy)
        tampered[index] = RecordedTurn(events: events, call: original.call, state: original.state, configuration: original.configuration)
        #expect(throws: CounterexampleReplayError.self) { try type(of: machine).verify(initial: [machine], property: property, turns: tampered) }
    }

    @Test("Forwarding preserves each alias hop and returns to the original caller")
    func forwardedAliases() async throws {
        let report = try await #check(ForwardedAliasOwner.self)
        #expect(report.claims["noDoubleAllocation"] == .held)
        #expect(report.claims["completed"] == .reached)
        #expect(ForwardedAliasOwner.Interleaving.capacities == [1, 1])
        #expect(AliasForwarder.Interleaving.capacities.isEmpty)
        let witness = try #require(report.witnesses["completed"])
        let turns = witness.steps.compactMap(\.turn)
        try checkPhysicalTurns(turns, path: ["shop", "buyer"])
        let delivered = turns.flatMap(\.events.delivered).filter { $0.sender == "inventory" }
        let addresses = delivered.compactMap(\.address)
        #expect(delivered.map(\.arguments) == [[.bool(true)], [.bool(false)]])
        #expect(addresses.map(\.operation) == ["Reserve", "Reserve"])
        #expect(addresses.map { $0.hops.map(\.role) } == [["shop", "buyer"], ["shop", "buyer"]])
        #expect(addresses.map { $0.hops.map(\.requirement) } == [["secondary", "secondary"], ["primary", "primary"]])
        let machine = try ForwardedAliasOwner.Interleaving.makeMachine()
        let property = try #require(ForwardedAliasOwner.Interleaving.Property.allCases.first {
            ForwardedAliasOwner.Interleaving.formalPropertyNames[$0] == "completed"
        })
        try type(of: machine).verify(initial: [machine], property: property, turns: turns)
        let index = try #require(turns.firstIndex { $0.events.delivered.first?.sender == "inventory" })
        for hopIndex in 0..<2 {
            var tampered = turns
            let original = tampered[index]
            var events = original.events
            let hop = try #require(events.delivered[0].address?.hops[hopIndex])
            events.delivered[0].address?.hops[hopIndex] = .init(role: hop.role, requirement: "primary", copy: hop.copy)
            tampered[index] = RecordedTurn(events: events, call: original.call, state: original.state, configuration: original.configuration)
            #expect(throws: CounterexampleReplayError.self) { try type(of: machine).verify(initial: [machine], property: property, turns: tampered) }
        }
    }
}
