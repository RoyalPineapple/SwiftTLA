@testable import SwiftTLA
import SwiftTLAMacros
import Testing

/// The built-in claim `NoStuckMailbox`: no mailbox waits for good for room in another. TLC finds the same.
@Suite("Mailboxes that wait on each other for room are stuck")
struct StuckMailboxTests {
    static func stuck<Spec: SystemSpecification>(_: Spec.Type) throws -> Bool
    where Spec.Configuration == EmptyModelConfiguration, SystemMachine<Spec>.Gateway == NoServices {
        typealias M = SystemMachine<Spec>
        let claim = try #require(Spec.stuckMailbox)
        let starts = try M.initialMachines(copies: [:])
        let report = try CheckRequest<M>("stuck", checking: [claim], deadlock: nil,
                                         starts: { _ in .init(states: starts, failures: []) })
            .checkReport(maximumStates: 10_000)
        if case .counterexample = report.outcome { return true }
        return false
    }

    /// Before, the check said held here, while TLC found NoStuckMailbox violated and the app hung.
    @Test func circleOfFullMailboxesIsStuck() throws {
        #expect(try Self.stuck(CircleDesk._SwiftTLASystem.self))
    }

    /// An input that can always run hides nothing: before, TLC's claim asked only that some step could run.
    @Test func circleBesideAnInputIsStuck() throws {
        #expect(try Self.stuck(EchoForeverDesk._SwiftTLASystem.self))
    }

    @Test func drainedMailboxesAreNotStuck() throws {
        #expect(try !Self.stuck(DrainedDesk._SwiftTLASystem.self))
        #expect(try !Self.stuck(UnevenDesk._SwiftTLASystem.self))
    }
}
