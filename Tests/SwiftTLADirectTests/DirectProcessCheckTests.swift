import SwiftTLADirect
import Testing

@Suite("A check runs processes written as async functions over synchronous turns")
struct DirectProcessCheckTests {
    @Test("SumSequence sums three numbers in three unfinished turns and finishes on the fourth")
    func sumSequenceFinishes() async throws {
        // By hand: n is 1, 2, 3 and 4 while the process awaits its turn, then the turn completes and the process
        // function returns. Five states, four transitions, one behind another.
        let report = try await check([SumSequenceDirectModel(seq: [3, 1, 4])])
        #expect(report.outcome == .holds)
        #expect(report.states == 5)
        #expect(report.transitions == 4)
        #expect(report.depth == 4)
    }

    @Test("Dijkstra's mutex with three processes has the published 90,882 states and 282,807 transitions")
    func dijkstraMutexMatchesThePublishedGraph() async throws {
        // tlaplus/Examples, specifications/dijkstra-mutex: TLC finds these counts on the original specification.
        let processes: [DijkstraMutexDirectModel.Process] = [.one, .two, .three]
        let report = try await check(
            processes.map { DijkstraMutexDirectModel(processes: processes, preferred: $0) },
            comparison: .exact, recordsTrace: false
        )
        #expect(report.outcome == .holds)
        #expect(report.states == 90_882)
        #expect(report.transitions == 282_807)
    }

    @Test("Without the final check two processes reach the critical section")
    func missingFinalCheckBreaksMutualExclusion() async throws {
        let processes: [DijkstraMutexDirectModel.Process] = [.one, .two]
        let report = try await check(
            processes.map { DijkstraMutexDirectModel(processes: processes, preferred: $0, exclusive: false) }
        )
        guard case .invariantViolated(let name, let trace) = report.outcome else {
            Issue.record("The defect was not found: \(report.outcome)")
            return
        }
        #expect(name == "mutualExclusion")
        // Each process announces, sees that it is its turn or takes the turn, begins the peer check and enters.
        #expect(trace.last?.state.mutualExclusion == false)
        #expect(trace.count >= 7)
        #expect(trace.dropFirst().allSatisfy { $0.action.hasSuffix("(one)") || $0.action.hasSuffix("(two)") })
    }

    @Test("A procedure called from two places returns to each, with the argument the state had at the call")
    func procedureCallsKeepTheirPlaceAndArguments() async throws {
        // By hand: the first call adds 1 twice. `raise` then keeps the amount at 1 or sets it to 5, and the second
        // call adds that twice, so the totals are 4 and 12. Three states before `raise`, then four on each branch:
        // the chosen amount, two additions and the end. Each state but the start is reached by one step.
        // With the amount still 1, the second call differs from the first only in the place that made it.
        let report = try await check([RepeatedCallDirectModel()])
        #expect(report.outcome == .holds)
        #expect(report.states == 11)
        #expect(report.transitions == 10)
        #expect(report.depth == 6)
    }
}
