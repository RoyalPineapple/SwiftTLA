@testable import SwiftTLA
import SwiftTLATesting
import Testing

struct LinkedAliasTests {
    @Test("Two required aliases share one inventory but preserve exact call routes")
    func directAliases() async throws {
        let report = try await #check(DirectAliasOwner.self)
        #expect(report.claims["noDoubleAllocation"] == .held)
        #expect(report.claims["completed"] == .reached)
        #expect(DirectAliasOwner.Machine.capacities == [1, 1])
        let witness = try #require(report.witnesses["completed"])
        let turns = witness.steps.compactMap(\.turn)
        let delivered = turns.flatMap(\.events.delivered).filter { $0.sender == "inventory" }
        let addresses = delivered.compactMap(\.address)
        #expect(delivered.map(\.arguments) == [[.bool(true)], [.bool(false)]])
        #expect(addresses.map(\.operation) == ["Reserve", "Reserve"])
        #expect(addresses.map { $0.hops.map(\.role) } == [["buyer"], ["buyer"]])
        #expect(addresses.map { $0.hops.map(\.requirement) } == [["secondary"], ["primary"]])

        let machine = try DirectAliasOwner.Machine.makeMachine()
        let property = try #require(DirectAliasOwner.Machine.Property.allCases.firstIndex {
            DirectAliasOwner.Machine.formalPropertyNames[$0] == "completed"
        })
        try machine.verify(turns, property: property)
        var tampered = turns
        let index = try #require(tampered.firstIndex { $0.events.delivered.first?.sender == "inventory" })
        let original = tampered[index]
        var events = original.events
        let hop = try #require(events.delivered[0].address?.hops.first)
        events.delivered[0].address?.hops[0] = .init(role: hop.role, requirement: "primary", copy: hop.copy)
        tampered[index] = RecordedTurn(events: events, call: original.call, state: original.state, configuration: original.configuration)
        #expect(throws: CounterexampleReplayError.self) { try machine.verify(tampered, property: property) }
    }

    @Test("Forwarding preserves each alias hop and returns to the original caller")
    func forwardedAliases() async throws {
        let report = try await #check(ForwardedAliasOwner.self)
        #expect(report.claims["noDoubleAllocation"] == .held)
        #expect(report.claims["completed"] == .reached)
        #expect(ForwardedAliasOwner.Machine.capacities == [1, 1])
        #expect(AliasForwarder.Machine.capacities.isEmpty)
        let witness = try #require(report.witnesses["completed"])
        let turns = witness.steps.compactMap(\.turn)
        let delivered = turns.flatMap(\.events.delivered).filter { $0.sender == "inventory" }
        let addresses = delivered.compactMap(\.address)
        #expect(delivered.map(\.arguments) == [[.bool(true)], [.bool(false)]])
        #expect(addresses.map(\.operation) == ["Reserve", "Reserve"])
        #expect(addresses.map { $0.hops.map(\.role) } == [["shop", "buyer"], ["shop", "buyer"]])
        #expect(addresses.map { $0.hops.map(\.requirement) } == [["secondary", "secondary"], ["primary", "primary"]])
        let machine = try ForwardedAliasOwner.Machine.makeMachine()
        let property = try #require(ForwardedAliasOwner.Machine.Property.allCases.firstIndex {
            ForwardedAliasOwner.Machine.formalPropertyNames[$0] == "completed"
        })
        try machine.verify(turns, property: property)
        let index = try #require(turns.firstIndex { $0.events.delivered.first?.sender == "inventory" })
        for hopIndex in 0..<2 {
            var tampered = turns
            let original = tampered[index]
            var events = original.events
            let hop = try #require(events.delivered[0].address?.hops[hopIndex])
            events.delivered[0].address?.hops[hopIndex] = .init(role: hop.role, requirement: "primary", copy: hop.copy)
            tampered[index] = RecordedTurn(events: events, call: original.call, state: original.state, configuration: original.configuration)
            #expect(throws: CounterexampleReplayError.self) { try machine.verify(tampered, property: property) }
        }
    }
}
