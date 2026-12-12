import Foundation
#if canImport(os)
import os
#endif
import Synchronization
import SwiftTLA

/// Counts the formal-value conversions of the `CountedInteger`s that share it.
final class ConversionCounter: Sendable {
    #if canImport(os)
    private let storage = OSAllocatedUnfairLock(initialState: 0)
    #else
    private let storage = Mutex(0)
    #endif
    var count: Int { storage.withLock { $0 } }
    func increment() { storage.withLock { $0 += 1 } }
    func reset() { storage.withLock { $0 = 0 } }
}

/// An integer whose formal value conversion (`tlaValue`) counts its calls. Its formal identity is its value.
struct CountedInteger: FormalCollectionElement, Hashable, Sendable {
    let value: Int
    let counter: ConversionCounter

    init(_ value: Int, counter: ConversionCounter) {
        self.value = value
        self.counter = counter
    }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.value == rhs.value }
    func hash(into hasher: inout Hasher) { hasher.combine(value) }

    static var defaultValue: Self { Self(0, counter: ConversionCounter()) }
    init?(formalValue: TLAValue) {
        guard case .int(let value) = formalValue else { return nil }
        self.init(value, counter: ConversionCounter())
    }
    var tlaValue: TLAValue {
        counter.increment()
        return .int(value)
    }
    static func _formallyEqual(_ lhs: Self, _ rhs: Self) -> Bool { lhs.value == rhs.value }
    static func _formalHash(_ value: Self, into hasher: inout Hasher) { hasher.combine(value.value) }
    static func equal(_ lhs: Self, _ rhs: Self) -> Bool { lhs.value == rhs.value }
    static func hash(_ value: Self, into hasher: inout Hasher) { hasher.combine(value.value) }
}
