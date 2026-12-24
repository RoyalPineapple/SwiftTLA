#if canImport(os)
import os
#else
import Synchronization
#endif

// The two primitives the link runtime is built on: a lock around a mailbox's state, and a counter an actor is woken
// by. `Mutex` and `Atomic` need macOS 15, and the library supports macOS 14, so on Apple platforms both are an
// unfair lock (as `Locked` is). Neither decides anything: the decisions are `AdmissionRules.admitsBatch` and
// `SystemScheduling`'s order and budget rules.

/// A value one thread at a time reads and writes. Unlike `Locked`, the body need not be `@Sendable`: a mailbox step
/// hands back the actors to wake through an `inout` it captures.
@usableFromInline
final class LinkLock<Value: Sendable>: Sendable {
    #if canImport(os)
    @usableFromInline let storage: OSAllocatedUnfairLock<Value>
    #else
    @usableFromInline let storage: Mutex<Value>
    #endif

    @usableFromInline
    init(_ value: Value) {
        #if canImport(os)
        storage = OSAllocatedUnfairLock(uncheckedState: value)
        #else
        storage = Mutex(value)
        #endif
    }

    @inlinable @inline(__always)
    func withLock<Result>(_ body: (inout Value) -> Result) -> Result {
        #if canImport(os)
        storage.withLockUnchecked(body)
        #else
        storage.withLock { body(&$0) }
        #endif
    }
}

/// An integer several threads read and change, each change whole.
@usableFromInline
final class LinkCounter: Sendable {
    #if canImport(os)
    @usableFromInline let storage: OSAllocatedUnfairLock<Int>
    #else
    @usableFromInline let storage: Atomic<Int>
    #endif

    @usableFromInline
    init(_ value: Int) {
        #if canImport(os)
        storage = OSAllocatedUnfairLock(initialState: value)
        #else
        storage = Atomic(value)
        #endif
    }

    @inlinable @inline(__always)
    func load() -> Int {
        #if canImport(os)
        storage.withLock { $0 }
        #else
        storage.load(ordering: .acquiring)
        #endif
    }

    @inlinable @inline(__always)
    func store(_ value: Int) {
        #if canImport(os)
        storage.withLock { $0 = value }
        #else
        storage.store(value, ordering: .releasing)
        #endif
    }

    /// Adds `amount` and returns the value before.
    @inlinable @inline(__always)
    func add(_ amount: Int) -> Int {
        #if canImport(os)
        storage.withLock { value in defer { value &+= amount }; return value }
        #else
        storage.wrappingAdd(amount, ordering: .acquiringAndReleasing).oldValue
        #endif
    }

    /// Sets `desired` if the value is still `expected`. True: it was, and is now `desired`.
    @inlinable @inline(__always)
    func exchange(expected: Int, desired: Int) -> Bool {
        #if canImport(os)
        storage.withLock { value in
            guard value == expected else { return false }
            value = desired
            return true
        }
        #else
        storage.compareExchange(expected: expected, desired: desired, ordering: .acquiringAndReleasing).exchanged
        #endif
    }
}
