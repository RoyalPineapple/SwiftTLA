@testable import CheckFixtures
@_spi(Checking) @testable import SwiftTLA
import SwiftTLATesting
import Testing

struct TurnEnablednessTests {
    @Test func inputSelectedOnlyByInvariant() async throws {
        let report = try await #check(QueryTrackedPanel.self, claims: \.tracksPress)
        #expect(report.outcome == .held)
        #expect(report.claims["tracksPress"] == .held)
        #expect(report.distinctStates == 2)
    }

    @Test func reportsTheSameSiteDuringExploration() async throws {
        let report = try await #check(QueryPanel.self)
        #expect(report.outcome == .held)
        #expect(report.claims["tracksSite"] == .held)
        #expect(report.claims["observedSilent"] == .reached)
        #expect(report.claims["pulseStaysEnabled"] == .held)
        #expect(report.distinctStates == 5)
    }

    @Test("A moving turn and an external input compete, and a silent turn remains observable")
    func selectedOccurrence() throws {
        let start = try _CheckedSubject<QueryPanel>(configuredWith: .init())
        let arm = _CheckedSubject<QueryPanel>.Action._inside_rack(._inside_clock(.arm))
        let pulse = _CheckedSubject<QueryPanel>.Action._inside_rack(._inside_clock(.pulse))
        let first = try start._liveState
        #expect(first.tracksSite)
        #expect(try !start._ownedEnabled(pulse))
        #expect(try !start._ownedEnabled(.observe))
        let armed = try #require(try start.successors().first(where: { $0.action == arm })?.machine)
        let claims = try start.temporalProperties(checking: [.pulseStaysEnabled])
        guard case .conditional(_, .always(let transition), _) = try #require(claims[.pulseStaysEnabled]) else {
            Issue.record("Expected a conditional step predicate")
            return
        }
        #expect(try transition(start.snapshot, armed.snapshot))
        #expect(try !transition(armed.snapshot, start.snapshot))
        let ready = try armed._liveState
        #expect(ready.tracksSite)
        #expect(ready.rack.clock.phase == 1)
        #expect(try armed._ownedEnabled(pulse))
        #expect(try armed._ownedEnabled(.observe))
        #expect(try armed.isEnabled(.observe))
        let competing = try armed.successors()
        let early = try #require(competing.first(where: { $0.action == .observe })?.machine)
        let earlyState = try early._liveState
        #expect(earlyState.seen && earlyState.rack.clock.phase == 1)
        let silent = try #require(competing.first(where: { $0.action == pulse })?.machine)
        #expect(try transition(armed.snapshot, silent.snapshot))
        let before = try silent._liveState
        #expect(before.tracksSite)
        #expect(before.rack.clock.phase == 2 && !before.seen)
        #expect(try silent._ownedEnabled(pulse))
        #expect(try !silent._ownedEnabled(arm))
        #expect(try !silent.isEnabled(pulse))
        #expect(try silent.isEnabled(.observe))
        let observed = try #require(try silent.successors().first(where: { $0.action == .observe })?.machine)
        let after = try observed._liveState
        #expect(after.observedSilent)
        let intact = try silent._liveState
        #expect(intact.structuralIdentity == before.structuralIdentity)
        #expect(!intact.seen && intact.rack.clock.phase == 2)
    }
}
