@testable import CheckFixtures
@_spi(Checking) @testable import SwiftTLA
import Testing

/// The Swift checker takes a service's outcomes from the runtime's `_serviceAttempt`, and the TLA+ export takes them
/// from the step the gate writes. These counts tie the two: TLC finds the same states and steps for each export
/// (`modelsWithServicesHaveTheStatesTLCFinds` in Tests/GateTests). TLC counts distinct labelled endpoints. Swift also retains every physical slot; at a
/// state where the process has finished, the Swift checker's stutter is TLC's `Terminating` step.
struct ServiceGraphTests {
    private func count<Machine: StateMachine>(_ machine: Machine, slots: Int) throws -> (states: Int, edges: Int)? {
        let report = try machine.checkReport(properties: [], checkDeadlock: false, maximumStates: 10_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("exploration did not finish:\n\(report)")
            return nil
        }
        let rows = graph.transitions
        #expect(rows.values.reduce(0) { $0 + $1.count } == slots)
        let distinct = rows.values.reduce(0) { total, row in
            total + Dictionary(grouping: row, by: \.action).values.reduce(0) {
                $0 + Set($1.map(\.target)).count
            }
        }
        return (rows.count, distinct)
    }

    @Test("The Swift checker finds the states and steps TLC finds for each model with services")
    func countsMatchTheExport() throws {
        let found: [(String, (states: Int, edges: Int)?, states: Int, edges: Int)] = [
            ("ServicePayment", try count(ServicePayment(configuredWith: .init()), slots: 14), 11, 14),
            ("ServiceLock", try count(ServiceLock(configuredWith: .init()), slots: 4), 4, 4),
            ("FailingPayment", try count(FailingPayment(configuredWith: .init()), slots: 16), 12, 16),
            ("FailingRefund", try count(FailingRefund(configuredWith: .init()), slots: 78), 43, 78),
            ("LibraryVisit", try count(LibraryVisit(configuredWith: .init()), slots: 16), 7, 10),
        ]
        for (name, counted, states, edges) in found {
            let got = try #require(counted, "\(name)")
            #expect(got.states == states && got.edges == edges, "\(name): \(got.states) states, \(got.edges) edges")
        }
    }
}
