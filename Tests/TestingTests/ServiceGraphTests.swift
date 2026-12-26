@testable import CheckFixtures
@_spi(Checking) @testable import SwiftTLA
import Testing

/// The Swift checker takes a service's outcomes from the runtime's `_serviceAttempt`, and the TLA+ export takes them
/// from the step the gate writes. These counts tie the two: TLC finds the same states and steps for each export
/// (`modelsWithServicesHaveTheStatesTLCFinds` in Tests/GateTests). A step counts once for each source and target; at a
/// state where the process has finished, the Swift checker's stutter is TLC's `Terminating` step.
struct ServiceGraphTests {
    private func count<Machine: StateMachine>(_ machine: Machine) throws -> (states: Int, edges: Int)? {
        let report = try machine.checkReport(properties: [], checkDeadlock: false, maximumStates: 10_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("exploration did not finish:\n\(report)")
            return nil
        }
        return (graph.transitions.count, graph.transitions.values.reduce(0) { $0 + $1.count })
    }

    @Test("The Swift checker finds the states and steps TLC finds for each model with services")
    func countsMatchTheExport() throws {
        let found: [(String, (states: Int, edges: Int)?, states: Int, edges: Int)] = [
            ("ServicePayment", try count(ServicePayment.Machine.makeMachine()), 11, 14),
            ("ServiceLock", try count(ServiceLock.Machine.makeMachine()), 4, 4),
            ("FailingPayment", try count(FailingPayment.Machine.makeMachine()), 12, 16),
            ("FailingRefund", try count(FailingRefund.Machine.makeMachine()), 43, 78),
            ("LibraryVisit", try count(LibraryVisit.Machine.makeMachine()), 7, 10),
        ]
        for (name, counted, states, edges) in found {
            let got = try #require(counted, "\(name)")
            #expect(got.states == states && got.edges == edges, "\(name): \(got.states) states, \(got.edges) edges")
        }
    }
}
