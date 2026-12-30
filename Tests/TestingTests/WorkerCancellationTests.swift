@testable import CheckFixtures
import Dispatch
import Foundation
#if canImport(os)
import os
#else
import Synchronization
#endif
@testable import SwiftTLA
@testable import SwiftTLATesting
import Testing

@Suite(.timeLimit(.minutes(1)))
struct WorkerCancellationTests {
    /// Records what the preparation lanes saw. No wait has a deadline, so a slow machine cannot fail the test;
    /// a lane that never sees its cancellation fails it by the suite's time limit.
    private final class Gate: Sendable {
        struct State: Sendable {
            var lanesWaiting = 0
            var lanesCancelled = 0
            var abandoned = false
            var nestedJobRan = false
        }

        #if canImport(os)
        private let storage = OSAllocatedUnfairLock(initialState: State())
        #else
        private let storage = Mutex(State())
        #endif
        private let entered = DispatchSemaphore(value: 0)

        var state: State { storage.withLock { $0 } }

        func nestedJobRan() { storage.withLock { $0.nestedJobRan = true } }

        /// Signals that a lane is working, then holds it until its wave is cancelled.
        func holdUntilCancelled() {
            storage.withLock { $0.lanesWaiting += 1 }
            entered.signal()
            while !LaneCancellation.isCancelled {
                if storage.withLock({ $0.abandoned }) { return }
                Thread.sleep(forTimeInterval: 0.001)
            }
            storage.withLock { $0.lanesCancelled += 1 }
        }

        /// Cancels `task` once a lane is working.
        func cancel<Success: Sendable>(_ task: Task<Success, any Error>) {
            Thread.detachNewThread { [entered] in
                entered.wait()
                task.cancel()
            }
        }

        /// Waits for `task`. When the time limit cancels the test, held lanes return uncounted, so the test
        /// fails and the run ends.
        func result<Success: Sendable>(of task: Task<Success, any Error>) async -> Result<Success, any Error> {
            let result = await withTaskCancellationHandler {
                await task.result
            } onCancel: {
                storage.withLock { $0.abandoned = true }
                entered.signal()
            }
            // Wakes the canceller if the task ended before any lane was held.
            entered.signal()
            return result
        }
    }

    @Test("Cancelling a check reaches every lane of the real preparation while they partition three stocks")
    func cancelsRealPreparation() async throws {
        typealias Machine = _CheckedSubject<TripleScopeStore>
        let starts = try Machine.initialMachines()
        let selection = try ClaimSelection<Machine>(model: "TripleScopeStore", selection: [])
        let request = CheckRequest<Machine>("TripleScopeStore", checking: selection.checked, deadlock: nil)
        let gate = Gate()
        let task = Task.detached {
            try request.linkedSearch(initial: starts, maximumStates: defaultCheckStateLimit, workers: 2, observe: { event in
                if case .partition(_, true) = event { gate.holdUntilCancelled() }
            })
        }
        gate.cancel(task)
        let result = await gate.result(of: task)
        let state = gate.state
        #expect(state.lanesWaiting > 0 && state.lanesCancelled == state.lanesWaiting)
        switch result {
        case .success: Issue.record("Cancelled preparation returned a plan")
        case .failure(let error): #expect(error is CancellationError)
        }
    }

    @Test("A preparation started inside a cancelled lane runs no job")
    func nestedPreparationSeesTheWave() async throws {
        let gate = Gate()
        let task = Task.detached {
            try LinkedPreparation(workers: 2).map([0, 1]) { _ -> Int in
                gate.holdUntilCancelled()
                return try LinkedPreparation(workers: 1).map([0]) { _ in
                    gate.nestedJobRan()
                    return 0
                }.count
            }
        }
        gate.cancel(task)
        let result = await gate.result(of: task)
        let state = gate.state
        #expect(!state.nestedJobRan && state.lanesWaiting > 0 && state.lanesCancelled == state.lanesWaiting)
        if case .success = result { Issue.record("Cancelled preparation returned results") }
    }
}
