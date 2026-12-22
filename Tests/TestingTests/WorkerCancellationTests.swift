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

struct WorkerCancellationTests {
    /// Records what the preparation lanes saw. Every wait has a deadline, so a lane that never sees its
    /// cancellation fails the test instead of hanging it.
    private final class Gate: Sendable {
        struct State: Sendable {
            var lanesWaiting = 0
            var lanesCancelled = 0
            var lanesTimedOut = 0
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
            let deadline = Date().addingTimeInterval(5)
            while !LaneCancellation.isCancelled {
                guard Date() < deadline else {
                    storage.withLock { $0.lanesTimedOut += 1 }
                    return
                }
                Thread.sleep(forTimeInterval: 0.001)
            }
            storage.withLock { $0.lanesCancelled += 1 }
        }

        /// Cancels `task` once a lane is working.
        func cancel<Success: Sendable>(_ task: Task<Success, any Error>) {
            Thread.detachNewThread { [entered] in
                _ = entered.wait(timeout: .now() + 4)
                task.cancel()
            }
        }
    }

    @Test("Cancelling a check reaches every lane of the real preparation while they partition three stocks")
    func cancelsRealPreparation() async throws {
        typealias Machine = TripleScopeStore.Machine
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
        let result = await task.result
        let state = gate.state
        #expect(state.lanesWaiting > 0 && state.lanesCancelled == state.lanesWaiting && state.lanesTimedOut == 0)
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
        let result = await task.result
        let state = gate.state
        #expect(!state.nestedJobRan && state.lanesTimedOut == 0)
        if case .success = result { Issue.record("Cancelled preparation returned results") }
    }
}
