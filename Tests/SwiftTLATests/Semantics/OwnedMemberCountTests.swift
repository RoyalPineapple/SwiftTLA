@testable import CheckFixtures
@_spi(Checking) @testable import SwiftTLA
import Testing

/// The Swift checker's counts for the models whose TLA+ the gate exports
/// (Tests/GateTests/OwnedMemberExportTests.swift); TLC finds the same, worked out by hand.
struct OwnedMemberCountTests {
    @Test("Both members owned: a press rings the bell and the chime hears it in the same step")
    func doorbell() throws {
        let report = try CheckRequest<_CheckedSubject<ExportDoorbell>>("owned doorbell",
            checking: Set(_CheckedSubject<ExportDoorbell>.Property.allCases), deadlock: nil).checkReport(maximumStates: 1_000)
        guard case .exhausted(let graph) = report.outcome else { Issue.record("\(report)"); return }
        #expect(graph.states.count == 3, "\(report)")
    }

    @Test("The holder takes an owned member's output after the call returns, so it sees the new count")
    func watcher() throws {
        let report = try CheckRequest<_CheckedSubject<TallyWatcher>>("tally watcher",
            checking: Set(_CheckedSubject<TallyWatcher>.Property.allCases), deadlock: nil).checkReport(maximumStates: 1_000)
        guard case .exhausted(let graph) = report.outcome else { Issue.record("\(report)"); return }
        #expect(graph.states.count == 3, "\(report)")
    }

    @Test("A member's linked member moves its messages in the holder's steps: the doorbell's eight states, held")
    func house() throws {
        let report = try CheckRequest<_CheckedSubject<LinkedDoorbellHouse>>("house",
            checking: Set(_CheckedSubject<LinkedDoorbellHouse>.Property.allCases), deadlock: nil).checkReport(maximumStates: 1_000)
        guard case .exhausted(let graph) = report.outcome else { Issue.record("\(report)"); return }
        #expect(graph.states.count == 8, "\(report)")
    }

    @Test("A request and its answer between a holder and its owned member end inside the step")
    func answering() throws {
        let report = try CheckRequest<_CheckedSubject<AnsweringHolder>>("answering holder",
            checking: Set(_CheckedSubject<AnsweringHolder>.Property.allCases), deadlock: nil).checkReport(maximumStates: 1_000)
        guard case .exhausted(let graph) = report.outcome else { Issue.record("\(report)"); return }
        #expect(graph.states.count == 3, "\(report)")
    }
}
