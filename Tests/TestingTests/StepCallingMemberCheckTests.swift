@testable import CheckFixtures
import SwiftTLA
@testable import SwiftTLATesting
import Testing

/// A process step that calls or reads an `@Owned` member runs in place on the model's struct. `#check` explores such a
/// model through the composer, from the struct (`LinkedCheck`); every other check path still refuses it.
@Suite("#check explores a model whose process steps call an owned member through the composer")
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

    @Test("Every check path refuses, not only #check")
    func everyPathRefuses() throws {
        let desk = try StepDesk.Machine.makeMachine()
        #expect(throws: StepsCallingMembersRefusal.self) {
            _ = try desk.checkReport(properties: [], checkDeadlock: false, maximumStates: 100)
        }
        #expect(throws: StepsCallingMembersRefusal.self) {
            _ = try desk.check(properties: [], checkDeadlock: false, maximumStates: 100)
        }
        #expect(throws: StepsCallingMembersRefusal.self) {
            _ = try ReachabilityGraph.check(initialMachines: [desk], maximumStates: 100)
        }
        #expect(throws: StepsCallingMembersRefusal.self) {
            var generator = SystemRandomNumberGenerator()
            _ = try MachineSimulator.run(initialMachines: [desk], maximumDepth: 5,
                                         checking: .init(properties: [], checkDeadlock: false), using: &generator)
        }
    }
}
