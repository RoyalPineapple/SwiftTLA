import Dispatch
import Foundation
#if canImport(os)
import os
#else
import Synchronization
#endif

/// One bounded team per check. Workers never submit work and then wait for it.
/// A wave owns at most one open graph per worker. The second pass shares those
/// graphs by value and publishes its results in input order.
package struct LinkedPreparation: Sendable {
    package enum Event: Sendable {
        case discovery(String, Bool)
        case partition(String, Bool)
    }

    package static let defaultWorkers = max(1, min(8, ProcessInfo.processInfo.activeProcessorCount - 1))
    let workers: Int
    let observe: (@Sendable (Event) -> Void)?

    init(workers: Int = 1, observe: (@Sendable (Event) -> Void)? = nil) {
        self.workers = min(8, max(1, workers))
        self.observe = observe
    }

    // Dispatch workers have no Swift task. Keep cancellation scoped to
    // this wave, including the time the caller waits for slower siblings.
    private final class Cancellation: Sendable {
        #if canImport(os)
        private let flag = OSAllocatedUnfairLock(initialState: false)
        #else
        private let flag = Mutex(false)
        #endif

        func cancel() { flag.withLock { $0 = true } }
        var cancelled: Bool { flag.withLock { $0 } }
    }

    @TaskLocal private static var wave: Cancellation?

    static func checkCancellation() throws {
        if Task.isCancelled {
            wave?.cancel()
            throw CancellationError()
        }
        if wave?.cancelled == true { throw CancellationError() }
    }

    static var isCancelled: Bool {
        Task.isCancelled || wave?.cancelled == true
    }

    private struct Jobs<Value: Sendable>: Sendable {
        var next = 0
        var cancelled = false
        var results: [Result<Value, any Error>?]
    }

    /// Lanes run on dispatch threads, which see neither the caller's task locals nor its cancellation. Each lane
    /// runs with the caller's pools, enclosing links and this wave's cancellation. The caller does no job itself: it
    /// watches for cancellation, and a cancelled caller cancels the wave and lets no lane start another job.
    func map<Input: Sendable, Output: Sendable>(
        _ inputs: [Input], _ work: @escaping @Sendable (Input) throws -> Output
    ) throws -> [Output] {
        // A map called from a lane has no task of its own: only the enclosing wave says it was cancelled.
        try Self.checkCancellation()
        let width = min(workers, inputs.count)
        guard width > 1 else {
            return try inputs.map {
                try Self.checkCancellation()
                return try work($0)
            }
        }
        let pools = MemberIDPools.current
        let cancellation = Cancellation()
        let enclosing = SystemLinkReference.enclosing
        let initial = Jobs<Output>(results: Array(repeating: nil, count: inputs.count))
        #if canImport(os)
        let jobs = OSAllocatedUnfairLock(initialState: initial)
        #else
        let jobs = Mutex(initial)
        #endif
        @Sendable func consume() {
            MemberIDPools.$current.withValue(pools) {
                SystemLinkReference.$enclosing.withValue(enclosing) {
                    while let index = jobs.withLock({ state -> Int? in
                        guard !state.cancelled, state.next < inputs.count else { return nil }
                        defer { state.next += 1 }
                        return state.next
                    }) {
                        let result = Result {
                            try Self.checkCancellation()
                            return try work(inputs[index])
                        }
                        jobs.withLock { state in
                            state.results[index] = result
                            if case .failure(let error) = result, error is CancellationError { state.cancelled = true }
                        }
                    }
                }
            }
        }
        @Sendable func run() {
            Self.$wave.withValue(cancellation) { consume() }
        }
        // Each lane has its own serial queue, which always gets a thread. Lanes on a shared concurrent queue waited
        // for threads that blocked callers held, and a caller waiting on such a lane never returned.
        let group = DispatchGroup()
        for lane in 0..<width {
            DispatchQueue(label: "SwiftTLA.linkedPreparation.\(lane)").async(group: group, execute: run)
        }
        while group.wait(timeout: .now() + .milliseconds(Self.cancellationPoll)) == .timedOut {
            if Self.isCancelled {
                cancellation.cancel()
                jobs.withLock { $0.cancelled = true }
            }
        }
        try Self.checkCancellation()
        return try jobs.withLock { $0.results }.map {
            guard let result = $0 else { throw CancellationError() }
            return try result.get()
        }
    }

    /// How often, in milliseconds, a waiting caller looks for its cancellation.
    private static let cancellationPoll = 5
}
