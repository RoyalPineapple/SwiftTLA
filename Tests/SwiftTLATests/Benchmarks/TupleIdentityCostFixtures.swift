import CompilerFixtures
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

@TLAModel(.fixture)
enum TupleViewIdentityModel {
    @_FixtureState struct State {
        var ledger: FormalDictionary<Int, Int>
        var step: Int = 0
    }

    enum Action: String, CaseIterable, Sendable { case advance }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { (scope: SpecificationScope) in
            let state = State.initially(in: scope, ledger: .value(FormalDictionary<Int, Int>.mapping(over: IntRange(1, through: 2)) { key in key }))
            Do(Action.advance, when: state.step == 0) { state.step.set(1) }
            StateView("fields", Pair.literal(state.ledger, state.step))
            StateView("evaluated", Pair.literal(state.step + 1, state.ledger))
        }
    }
}

@TLAModel(.fixture)
enum TupleViewAdmissionModel {
    @_FixtureState struct State {
        var offsets: ZeroBasedSequence<Int>
        var key: Int
        var omitted: Int
    }

    enum Action: String, CaseIterable, Sendable { case stay }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { (scope: SpecificationScope) in
            let state = State.initially(in: scope,
                offsets: .value(ZeroBasedSequence<Int>.literal(7)),
                key: .oneOf(IntRange(0, through: 1)),
                omitted: .oneOf(IntRange(0, through: 1)))
            Do(Action.stay) { Assign(state.omitted, to: state.omitted) }
            StateView("evaluated", Pair.literal(state.offsets, state.key + 1))
        }
    }
}
