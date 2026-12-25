@testable import CheckFixtures
import Synchronization
import SwiftTLA
@testable import SwiftTLATesting
import Testing

/// A process step that calls or reads an `@Owned` member runs in place on the model's struct. Until `#check` explores
/// through the composer, it must refuse such a model, at any depth, rather than report on steps it never ran.
@Suite("#check refuses a model whose process steps call an owned member")
struct StepCallingMemberCheckTests {
    /// Whether the refusal's own words were recorded at the `#check`.
    private final class Refused: Sendable {
        let seen = Mutex(false)
    }

    @Test("The holder whose own step calls its member", arguments: ["desk", "office"])
    func refused(_ which: String) async throws {
        let refused = Refused()
        try await withKnownIssue {
            switch which {
            case "desk": _ = try await #check(StepDesk.self)
            default: _ = try await #check(StepOffice.self)
            }
        } matching: { issue in
            // The check ends without a report, and only because of the refusal: any other issue fails the test.
            if issue.error is CheckReportUnavailable { return true }
            let named = issue.comments.contains { $0.rawValue.contains("StepDesk.tick call or read an @Owned member") }
            if named { refused.seen.withLock { $0 = true } }
            return named
        }
        #expect(refused.seen.withLock { $0 }, "the refusal was not recorded")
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
