@testable import CheckFixtures
@_spi(Checking) import SwiftTLA
@testable import SwiftTLATesting
import Testing

@Suite("The public checker runs steps that call owned members")
struct StepCallingMemberCheckTests {
    @Test("The holder whose own step calls its member holds, over TLC's four states")
    func deskHolds() async throws {
        let report = try await #check(StepDesk.self)
        #expect(report.outcome == .held)
        #expect(report.distinctStates == 4)
        #expect(report.claims["lampFollowsTicks"] == .held)
    }

    @Test("A holder of that holder holds too")
    func officeHolds() async throws {
        let report = try await #check(StepOffice.self)
        #expect(report.outcome == .held)
        #expect(report.distinctStates == 4)
    }

    @Test("A claim the member-calling step breaks fails, with the steps to it")
    func overrunBreaks() async throws {
        let report = try await #check(StepDeskOverrun.self, failing: \.belowTwo)
        #expect(report.outcome == .violated("belowTwo"))
        #expect(report.trace?.steps.count == 3)
    }

    @Test("Graph capture observes the same four Desk states")
    func capturedDesk() throws {
        let desk = try _CheckedSubject<StepDesk>(configuredWith: .init())
        let report = try desk.checkReport(properties: [], checkDeadlock: false, maximumStates: 100)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("Desk search did not exhaust")
            return
        }
        #expect(graph.transitions.count == 4)
    }
}
