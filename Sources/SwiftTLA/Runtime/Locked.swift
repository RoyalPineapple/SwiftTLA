#if canImport(os)
import os
#else
import Synchronization
#endif

/// A value that one task at a time reads and writes.
final class Locked<Value: Sendable>: Sendable {
    #if canImport(os)
    private let storage: OSAllocatedUnfairLock<Value>
    #else
    private let storage: Mutex<Value>
    #endif

    init(_ value: Value) {
        #if canImport(os)
        storage = OSAllocatedUnfairLock(initialState: value)
        #else
        storage = Mutex(value)
        #endif
    }

    func withLock<Result: Sendable>(_ body: @Sendable (inout Value) throws -> Result) rethrows -> Result {
        #if canImport(os)
        try storage.withLock(body)
        #else
        try storage.withLock { try body(&$0) }
        #endif
    }
}
