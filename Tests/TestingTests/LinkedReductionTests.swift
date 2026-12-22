import SwiftTLA
import SwiftTLATesting
import Testing

struct LinkedReductionTests {
    @Test("An ordinary report expands eight parent keys and replays its six-step goal")
    func automatic() async throws {
        let report = try await #check(FiniteDoorbell.self)
        let role = try #require(report.linkedRoles?.first)
        #expect(role.name == "chime")
        #expect(role.states == 5)
        #expect(role.edges == 6)
        #expect(role.classes == 3)
        #expect(role.fallback == nil)
        #expect(report.distinctStates == nil)
        #expect(report.exploredKeys == 8)
        #expect(report.claims["both"] == .reached)
        #expect(report.witnesses["both"]?.steps.count == 7)
        #expect(report.replayedLinkedWitnesses == true)
        #expect(report.description.contains("3 validated classes"))
    }

    @Test("A concrete limit still counts both debug values at every nonzero counter")
    func concreteLimit() async throws {
        let report = try await #check(FiniteDoorbell.self, maximumStates: 20)
        #expect(report.distinctStates == 14)
        #expect(report.exploredKeys == nil)
        #expect(report.linkedRoles?.first?.fallback == "concrete state limit")
        #expect(report.reductionUnavailable == "a state limit was given")
    }

    @Test("Identical requests and destinations retain both replies through queues and actor replay")
    func replay() async throws {
        let report = try await #check(RejectSecond.self, failing: \.acceptsOnlyOne)
        #expect(report.linkedRoles?.first?.classes == 1)
        #expect(report.replayedLinkedWitnesses == true)
        let steps = try #require(report.trace).steps
        #expect(steps.count == 4)
        #expect(steps[2].turn?.events.pending.first?.arguments == [.int(2)])
        #expect(steps[3].turn?.events.delivered.first?.arguments == [.int(2)])
        let actual = try report.replay(on: RejectSecond.Machine.self)
        let actor = try await report.replay(on: RejectSecond.Machine.Actor.self)
        #expect(try actual._liveState.answer == 2)
        #expect(actual.snapshot == actor.snapshot)
    }
}
