import Dispatch
import Foundation
#if canImport(Darwin)
import Darwin
#endif
#if canImport(os)
import os
#else
import Synchronization
#endif

/// Parsing and composed checking both use deep call stacks. A Swift Testing
/// worker on Darwin can have only 512 KB even for a normal debug build.
package enum CompilerStack {
    /// SwiftParser defaults to a shallower limit in Debug. Use the same
    /// source limit and stack budget for the plugin and the native compiler.
    package static let maximumNestingLevel = 256
    package static let parserStack = 12 << 20

    package static func run<Value: Sendable>(
        required: Int = 4 << 20, _ body: @escaping @Sendable () -> Value
    ) -> Value {
        #if canImport(Darwin)
        let caller = pthread_self()
        let bottom = UInt(bitPattern: pthread_get_stackaddr_np(caller)) - UInt(pthread_get_stacksize_np(caller))
        var local = UInt8(0)
        if withUnsafePointer(to: &local, { UInt(bitPattern: $0) >= bottom + UInt(required) }) {
            return body()
        }
        #endif

        let result = StackResult<Value>()
        let thread = Thread { result.complete(with: body()) }
        // SwiftParser's nesting bound limits recursion depth. Its Debug frames can still exceed
        // the stack of a cooperative executor worker before reaching that bound.
        thread.stackSize = 16 << 20
        #if canImport(Darwin)
        // The caller waits synchronously for this parse, including on user-initiated tasks.
        thread.qualityOfService = Thread.current.qualityOfService
        #endif
        thread.start()
        return result.wait()
    }

    private final class StackResult<Value: Sendable>: Sendable {
        private let ready = DispatchSemaphore(value: 0)
        #if canImport(os)
        private let storage = OSAllocatedUnfairLock<Value?>(initialState: nil)
        #else
        private let storage = Mutex<Value?>(nil)
        #endif

        func complete(with result: Value) {
            storage.withLock { $0 = result }
            ready.signal()
        }

        func wait() -> Value {
            ready.wait()
            guard let value = storage.withLock({ $0 }) else { preconditionFailure("The stack thread signalled before storing its result.") }
            return value
        }
    }
}
