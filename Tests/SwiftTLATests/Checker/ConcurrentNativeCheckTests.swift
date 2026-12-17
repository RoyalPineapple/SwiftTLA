#if compiler(>=6.2)
@_spi(NativeCheckConcurrency) import SwiftTLA
import Testing

struct ConcurrentNativeCheckTests {
    enum Caller: CaseIterable, Sendable {
        case mainActor, ordinaryActor
    }

    private enum Outcome: Equatable, Sendable {
        case returnedReport
        case cancelled(callerWasCancelled: Bool)
    }

    private actor OrdinaryCaller {
        func check(_ start: ExplorationDriverProbe) async throws -> CheckReport<ExplorationDriverProbe> {
            try await start.checkReportAsync(properties: [], checkDeadlock: false, maximumStates: 3)
        }
    }

    @Test("The asynchronous check runs the comparison the caller names and otherwise keeps the synchronous default")
    func comparesStatesAsRequested() async throws {
        let start = try ExactExplorationCounter.Machine.makeMachine(.init(value: 0))
        let named = try await start.checkReportAsync(properties: [.Bounded], checkDeadlock: false, maximumStates: 3,
                                                     stateComparison: .exact)
        #expect(named.stateComparison == .exact)
        #expect(named.coverage.exactExplorationUnmetReasons(requiring: [.Bounded]) == [.startsNotExhaustive(.currentSnapshot)])

        let ordinary = try await start.checkReportAsync(properties: [.Bounded], checkDeadlock: false, maximumStates: 3)
        #expect(ordinary.stateComparison == .fingerprint64)
    }

    @MainActor
    @Test("Live cancellation leaves the terminal state unexpanded and returns no report",
          .timeLimit(.minutes(1)), arguments: Caller.allCases)
    func cancelsDuringTraversal(caller: Caller) async throws {
        let start = ExplorationDriverProbe(snapshot: .root, includesReturn: false)
        let baseline = try start.checkReport(properties: [], checkDeadlock: false, maximumStates: 3)
        guard case .exhausted(let graph) = baseline.outcome else {
            Issue.record("The same search must exhaust when it is allowed to continue")
            return
        }
        #expect(graph.transitions[.middle]?.map(\.target) == [.terminal])
        #expect(graph.transitions[.terminal]?.isEmpty == true)

        let (expansions, observation) = AsyncStream<ExplorationDriverProbe.Snapshot>.makeStream()
        let interrupting = ExplorationDriverProbe(snapshot: .root, includesReturn: false, expansion: { source in
            observation.yield(source)
            if source == .middle {
                // The driver has already expanded root and retained its edge to middle.
                withUnsafeCurrentTask { $0?.cancel() }
            }
        })
        let task = Task { () async throws -> Outcome in
            defer { observation.finish() }
            do {
                switch caller {
                case .mainActor:
                    _ = try await interrupting.checkReportAsync(properties: [], checkDeadlock: false, maximumStates: 3)
                case .ordinaryActor:
                    _ = try await OrdinaryCaller().check(interrupting)
                }
                return .returnedReport
            } catch is CancellationError {
                return .cancelled(callerWasCancelled: Task.isCancelled)
            }
        }

        let outcome = try await task.value
        #expect(outcome == .cancelled(callerWasCancelled: true))
        var observed: [ExplorationDriverProbe.Snapshot] = []
        for await source in expansions { observed.append(source) }
        #expect(observed == [.root, .middle])
    }
}
#endif
