#if canImport(os)
import os
#else
import Synchronization
#endif

/// Cancellation for work on dispatch threads, which run no Swift task. A lane runs with the flag of the
/// wave that started it. Work on a lane reads that flag; work in a task reads the task's cancellation too.
package enum LaneCancellation {
    package final class Flag: Sendable {
        #if canImport(os)
        private let flag = OSAllocatedUnfairLock(initialState: false)
        #else
        private let flag = Mutex(false)
        #endif

        package init() {}
        package func cancel() { flag.withLock { $0 = true } }
        package var cancelled: Bool { flag.withLock { $0 } }
    }

    @TaskLocal package static var current: Flag?

    /// A cancelled task also cancels the wave it runs, so that wave's lanes stop.
    package static func check() throws {
        if Task.isCancelled {
            current?.cancel()
            throw CancellationError()
        }
        if current?.cancelled == true { throw CancellationError() }
    }

    package static var isCancelled: Bool {
        Task.isCancelled || current?.cancelled == true
    }
}
