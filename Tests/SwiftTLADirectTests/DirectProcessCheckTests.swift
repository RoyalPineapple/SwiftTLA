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

    @Test("A process function runs once for its start and once for each result of each await")
    func controlGraphIsObservedFromTheProcessFunction() async throws {
        let sum = try await ProcessControlGraph(observing: SumSequenceDirectModel(seq: [3, 1, 4]))
        #expect(sum.starts.count == 1)
        #expect(sum.observedRuns == 2)
        // Thirteen awaits, three of them with two results, for each of two processes, and one run to start each.
        let processes: [DijkstraMutexDirectModel.Process] = [.one, .two]
        let mutex = try await ProcessControlGraph(observing: DijkstraMutexDirectModel(processes: processes, preferred: .one))
        // Four of those runs arrive at an await that an earlier run found. Each is followed once more with every
        // result of that await, to see that the function carries on in the same way: Li1 twice (two results), Li3d
        // and Li0 once.
        #expect(mutex.observedRuns == 2 * (1 + 13 + 3 + 2 + 2 + 1 + 1))
        #expect(mutex.starts.first == mutex.starts.last)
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
        #expect(name == "MutualExclusion")
        // Each process announces, sees that it is its turn or takes the turn, begins the peer check and enters.
        #expect(trace.last?.state.mutualExclusion == false)
        #expect(trace.count >= 7)
        #expect(trace.dropFirst().allSatisfy { $0.action.hasSuffix("(one)") || $0.action.hasSuffix("(two)") })
    }

    @Test("A process function that keeps a count in a local variable across awaits is refused")
    func localStateAcrossAwaitsIsRefused() async {
        await #expect {
            try await check([LocalCounterDirectModel()])
        } throws: { error in
            guard case .dependsOnEarlierTurns(turn: "tick", _, _) = error as? ProcessControlError else { return false }
            return true
        }
    }
}
