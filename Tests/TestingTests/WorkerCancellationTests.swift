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
        case worker
    }

    private final class Gate: Sendable {
        struct State: Sendable {
            var callerThread: ObjectIdentifier?
            var lanesEntered = 0
            var lanesCancelled = 0
            var lanesTimedOut = 0
            var callerRanJob = false
            var promptCancellation = false
        }

        #if canImport(os)
        private let storage = OSAllocatedUnfairLock(initialState: State())
        #else
        private let storage = Mutex(State())
        #endif
        private let laneEntered = DispatchSemaphore(value: 0)
        private let laneFinished = DispatchSemaphore(value: 0)
        private let coordinatorFinished = DispatchSemaphore(value: 0)

        var state: State { storage.withLock { $0 } }

        func recordCaller() { storage.withLock { $0.callerThread = ObjectIdentifier(Thread.current) } }

        /// Each lane polls for cancellation until the caller is cancelled, or fails after ten seconds.
        func runJob(_ input: Int) throws -> Int {
            storage.withLock {
                $0.lanesEntered += 1
                if $0.callerThread == ObjectIdentifier(Thread.current) { $0.callerRanJob = true }
            }
            laneEntered.signal()
            defer { laneFinished.signal() }
            let deadline = Date().addingTimeInterval(10)
            while Date() < deadline {
                do {
                    try LinkedPreparation.checkCancellation()
                } catch is CancellationError {
                    storage.withLock { $0.lanesCancelled += 1 }
                    throw CancellationError()
                }
                Thread.sleep(forTimeInterval: 0.002)
            }
            storage.withLock { $0.lanesTimedOut += 1 }
            throw Watchdog.worker
        }

        /// Both lanes are running and the caller is waiting for them when the task is cancelled.
        func coordinate(cancel: () -> Void) {
            defer { coordinatorFinished.signal() }
            let entered = (0..<2).allSatisfy { _ in laneEntered.wait(timeout: .now() + 4) == .success }
            Thread.sleep(forTimeInterval: 0.05)
            let stillRunning = state.lanesCancelled == 0 && state.lanesTimedOut == 0
            cancel()
            let stopped = (0..<2).allSatisfy { _ in laneFinished.wait(timeout: .now() + 3) == .success }
            storage.withLock {
                $0.promptCancellation = entered && stillRunning && stopped && $0.lanesCancelled == 2
            }
        }

        func joinCoordinator() -> Bool {
            coordinatorFinished.wait(timeout: .now() + 12) == .success
        }
    }

    private static func run(_ gate: Gate) throws -> [Int] {
        gate.recordCaller()
        return try LinkedPreparation(workers: 2).map([0, 1]) { try gate.runJob($0) }
    }

    @Test("Cancellation reaches every polling lane while the caller waits for them")
    func forwardsParentCancellation() async throws {
        let gate = Gate()
        let task = Task.detached { try Self.run(gate) }
        Thread.detachNewThread { gate.coordinate { task.cancel() } }
        let result = await task.result
        let joined = gate.joinCoordinator()
        #expect(joined)
        let state = gate.state
        // The caller runs no job: it only watches for cancellation while the lanes work.
        #expect(state.lanesEntered == 2 && !state.callerRanJob)
        #expect(state.lanesCancelled == 2 && state.lanesTimedOut == 0)
        #expect(state.promptCancellation)
        switch result {
        case .success:
            Issue.record("Cancelled preparation returned results")
        case .failure(let error):
            #expect(error is CancellationError)
        }
    }

    private final class Ran: Sendable {
        #if canImport(os)
        private let storage = OSAllocatedUnfairLock(initialState: false)
        #else
        private let storage = Mutex(false)
        #endif
        func set() { storage.withLock { $0 = true } }
        var value: Bool { storage.withLock { $0 } }
    }

    @Test("A preparation started inside a cancelled lane runs no job")
    func nestedPreparationSeesTheWave() async throws {
        let ran = Ran()
        let entered = DispatchSemaphore(value: 0)
        let task = Task.detached {
            try LinkedPreparation(workers: 2).map([0, 1]) { _ -> Int in
                entered.signal()
                let deadline = Date().addingTimeInterval(5)
                while !LinkedPreparation.isCancelled, Date() < deadline { Thread.sleep(forTimeInterval: 0.001) }
                return try LinkedPreparation(workers: 1).map([0]) { _ in
                    ran.set()
                    return 0
                }.count
            }
        }
        Thread.detachNewThread {
            _ = entered.wait(timeout: .now() + 4)
            task.cancel()
        }
        let result = await task.result
        #expect(!ran.value)
        if case .success = result { Issue.record("Cancelled preparation returned results") }
    }
}

