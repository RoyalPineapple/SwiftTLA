import Dispatch
import Foundation
#if canImport(os)
import os
#else
import Synchronization
#endif
@testable import SwiftTLA
import Testing

struct WorkerCancellationTests {
    private enum Watchdog: Error {
        case caller, worker
    }

    private final class Gate: Sendable {
        struct State: Sendable {
            var callerReceivedJob = false
            var backgroundReceivedJob = false
            var backgroundCancelled = false
            var backgroundTimedOut = false
            var promptCancellation = false
        }

        #if canImport(os)
        private let storage = OSAllocatedUnfairLock(initialState: State())
        #else
        private let storage = Mutex(State())
        #endif
        private let callerFinished = DispatchSemaphore(value: 0)
        private let backgroundEntered = DispatchSemaphore(value: 0)
        private let backgroundFinished = DispatchSemaphore(value: 0)
        private let backgroundReadyForCaller = DispatchSemaphore(value: 0)
        private let coordinatorFinished = DispatchSemaphore(value: 0)

        var state: State { storage.withLock { $0 } }

        func runJob(_ input: Int, caller: ObjectIdentifier) throws -> Int {
            if ObjectIdentifier(Thread.current) == caller {
                storage.withLock { $0.callerReceivedJob = true }
                guard backgroundReadyForCaller.wait(timeout: .now() + 4) == .success else { throw Watchdog.caller }
                callerFinished.signal()
                return input
            }

            storage.withLock { $0.backgroundReceivedJob = true }
            backgroundEntered.signal()
            backgroundReadyForCaller.signal()
            defer { backgroundFinished.signal() }
            let deadline = Date().addingTimeInterval(10)
            while Date() < deadline {
                do {
                    try LinkedPreparation.checkCancellation()
                } catch is CancellationError {
                    storage.withLock { $0.backgroundCancelled = true }
                    throw CancellationError()
                }
                Thread.sleep(forTimeInterval: 0.002)
            }
            storage.withLock { $0.backgroundTimedOut = true }
            throw Watchdog.worker
        }

        func coordinate(cancel: () -> Void) {
            defer { coordinatorFinished.signal() }
            let callerReady = callerFinished.wait(timeout: .now() + 4) == .success
            let backgroundReady = backgroundEntered.wait(timeout: .now() + 4) == .success
            // Let the calling lane return from its last job and enter the join.
            Thread.sleep(forTimeInterval: 0.05)
            let workerStillRunning = !state.backgroundCancelled && !state.backgroundTimedOut
            cancel()
            let stopped = backgroundFinished.wait(timeout: .now() + 3) == .success
            storage.withLock {
                $0.promptCancellation = callerReady && backgroundReady && workerStillRunning && stopped && $0.backgroundCancelled
            }
        }

        func joinCoordinator() -> Bool {
            coordinatorFinished.wait(timeout: .now() + 12) == .success
        }
    }

    // Thread identity is read in synchronous code so the two actual lanes are
    // distinguished even when the background lane claims the first input.
    private static func run(_ gate: Gate) throws -> [Int] {
        let caller = ObjectIdentifier(Thread.current)
        return try LinkedPreparation(workers: 2).map([0, 1]) { input in
            try gate.runJob(input, caller: caller)
        }
    }

    @Test("Cancellation reaches a polling GCD worker while the caller joins the worker")
    func forwardsParentCancellation() async throws {
        let gate = Gate()
        let task = Task.detached { try Self.run(gate) }
        Thread.detachNewThread { gate.coordinate { task.cancel() } }
        let result = await task.result
        let joined = gate.joinCoordinator()
        #expect(joined)
        let state = gate.state
        #expect(state.callerReceivedJob && state.backgroundReceivedJob)
        #expect(state.backgroundCancelled && !state.backgroundTimedOut)
        #expect(state.promptCancellation)
        switch result {
        case .success:
            Issue.record("Cancelled preparation returned results")
        case .failure(let error):
            #expect(error is CancellationError)
        }
    }
}
