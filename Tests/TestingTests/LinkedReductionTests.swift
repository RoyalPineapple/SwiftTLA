@testable import CheckFixtures
import SwiftTLA
import SwiftTLATesting
import Testing

struct LinkedReductionTests {
    @Test("An ordinary report expands eight parent keys and checks its six-step goal on the concrete model")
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

    @Test("Identical requests and destinations retain both replies through queues")
    func identicalReplies() async throws {
        let report = try await #check(RejectSecond.self, claims: \.acceptsOnlyOne, failing: \.acceptsOnlyOne)
        #expect(report.linkedRoles?.first?.classes == 1)
        #expect(report.replayedLinkedWitnesses == true)
        let steps = try #require(report.trace).steps
        #expect(steps.count == 4)
        #expect(steps[2].turn?.events.pending.first?.arguments == [.int(2)])
        #expect(steps[3].turn?.events.delivered.first?.arguments == [.int(2)])
    }

    @Test("An observed refusal is covered but a new argument invalidates the receiver classes before merging")
    func internalCallOutsideExternalDomain() async throws {
        let covered = try await #check(NarrowLinkedOwner.self, configuration: .init(highest: 1), claims: \.noHit)
        let role = try #require(covered.linkedRoles?.first)
        #expect(role.states == 2 && role.classes == 1)
        #expect(covered.recovery == nil && covered.claims["noHit"] == .held)
        #expect(covered.exploredKeys == 3)

        let automatic = try await #check(NarrowLinkedOwner.self, configuration: .init(highest: 2),
                                         claims: \.noHit, failing: \.noHit)
        let concrete = try await #check(NarrowLinkedOwner.self, configuration: .init(highest: 2),
                                        claims: \.noHit, failing: \.noHit, maximumStates: 100)
        #expect(automatic.recovery?.reason == .projectionFailed)
        #expect(automatic.claims == ["noHit": .violated])
        #expect(automatic.trace == concrete.trace)
        let trace = try #require(automatic.trace)
        #expect(trace.steps.count == 6)
        let deliveries = trace.steps.flatMap { $0.turn?.events.delivered ?? [] }
        #expect(deliveries.map(\.effect) == ["put", "put", "hit"])
        #expect(deliveries.map(\.arguments) == [[.int(0)], [.int(2)], []])
    }
}
