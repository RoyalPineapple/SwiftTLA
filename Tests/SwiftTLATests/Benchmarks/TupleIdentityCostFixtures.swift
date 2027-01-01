import Foundation
#if canImport(os)
import os
#endif
import Synchronization
import SwiftTLA
import SwiftTLAMacros

/// Counts the formal-value conversions of the `CountedInteger`s that share it.
final class ConversionCounter: Sendable {
    #if canImport(os)
    private let storage = OSAllocatedUnfairLock(initialState: 0)
    #else
    private let storage = Mutex(0)
    #endif
    var count: Int { storage.withLock { $0 } }
    func increment() { storage.withLock { $0 += 1 } }
}

/// An integer that counts formal conversions and compares by magnitude under Swift equality.
struct CountedInteger: FormalCollectionElement, Hashable, Sendable {
    let value: Int
    let counter: ConversionCounter
    let sourceReads: ConversionCounter?

    init(_ value: Int, counter: ConversionCounter, sourceReads: ConversionCounter? = nil) {
        self.value = value
        self.counter = counter
        self.sourceReads = sourceReads
    }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.value.magnitude == rhs.value.magnitude }
    func hash(into hasher: inout Hasher) { hasher.combine(value.magnitude) }

    static var defaultValue: Self { Self(0, counter: ConversionCounter()) }
    init?(formalValue: TLAValue) {
        guard case .int(let value) = formalValue else { return nil }
        self.init(value, counter: ConversionCounter())
    }
    var tlaValue: TLAValue {
        counter.increment()
        return .int(value)
    }
    var sourceIssue: SourceModelIssue? {
        sourceReads?.increment()
        return nil
    }
    static func _formallyEqual(_ lhs: Self, _ rhs: Self) -> Bool { lhs.value == rhs.value }
    static func _formalHash(_ value: Self, into hasher: inout Hasher) { _FormalHash.integer(value.value, into: &hasher) }
    static func equal(_ lhs: Self, _ rhs: Self) -> Bool { lhs.value == rhs.value }
    static func hash(_ value: Self, into hasher: inout Hasher) { hasher.combine(value.value) }
}

/// Two tuple views: one of stored fields, one with a computed member.
@TLAModel
struct TupleViewIdentityModel {
    private(set) var ledger: FormalDictionary<Int, Int> = [1: 1, 2: 2]
    private(set) var step: Int = 0

    @Action mutating func advance() throws {
        try #when(step == 0)
        step = 1
    }

    @StateView var fields: Pair<FormalDictionary<Int, Int>, Int> { Pair(first: ledger, second: step) }
    @StateView var evaluated: Pair<Int, FormalDictionary<Int, Int>> { Pair(first: step + 1, second: ledger) }
}

/// Both views omit `omitted`, so the four starts merge into two representatives.
@TLAModel
struct TupleViewAdmissionModel {
    private(set) var offsets: ZeroBasedSequence<Int> = ZeroBasedSequence<Int>([7])
    private(set) var key: Int = #anyOf(0...1)
    private(set) var omitted: Int = #anyOf(0...1)

    @Action mutating func stay() throws {
        try #when(true)
    }

    @StateView var fields: Pair<ZeroBasedSequence<Int>, Int> { Pair(first: offsets, second: key) }
    @StateView var evaluated: Pair<ZeroBasedSequence<Int>, Int> { Pair(first: offsets, second: key + 1) }
}
