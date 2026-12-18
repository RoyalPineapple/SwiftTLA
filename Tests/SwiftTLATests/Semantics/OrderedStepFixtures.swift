import SwiftTLA
import SwiftTLAMacros

/// One turn repeated forever. The second write reads the first write's value.
@TLAModel(named: "OrderedAlgorithmCopyProofModel")
struct OrderedAlgorithmCopyProofModel {
    private(set) var first = 1
    private(set) var second = 2

    @Process("algorithm", label: "OrderedAlgorithmCopyProofModel")
    private static func run() async throws {
        while true {
            try await copy()
        }
    }

    @Step private mutating func copy() {
        first = second
        second = first
    }
}

/// Copies once, then restores the start, then ends.
@TLAModel(named: "SequentialCopyProofModel")
struct SequentialCopyProofModel {
    private(set) var first = 1
    private(set) var second = 2

    @Process("algorithm", label: "SequentialCopyProofModel")
    private static func run() async throws {
        try await copy()
        try await finish()
    }

    @Step private mutating func copy() {
        first = second
        second = first
    }

    @Step private mutating func finish() {
        first = 1
        second = 2
    }
}

/// `second` starts from a sum over `first`'s start.
@TLAModel(named: "SequentialDependentIntInitialProofModel")
struct SequentialDependentIntInitialProofModel {
    private(set) var first = 1
    private(set) var second: Int

    init() {
        second = (first + 2) + 1
    }

    @Process("algorithm")
    private static func run() async throws {
        try await advance()
    }

    @Step private mutating func advance() { first = second + 1 }
}

/// Independent steps: their writes compose in order. A turn of a process is a PlusCal label, which assigns each
/// variable at most once.
@TLAModel(named: "OrderedCopy")
struct OrderedCopyModel {
    private(set) var x = 1
    private(set) var y = 0

    @Action mutating func copy() throws {
        try require(x == 1)
        x += 1
        y = x
    }

    @Action mutating func repeatWrites() throws {
        try require(x == 2)
        x += 1
        x += 1
    }
}

/// Two writes of the same value: each later read takes the write just before it.
@TLAModel
struct EqualWriteReadModel {
    private(set) var source = 0
    private(set) var earlier = 0
    private(set) var later = 0

    @Action mutating func copy() {
        source = 7
        earlier = source
        source = 7
        later = source
    }
}

/// The second addition overflows.
@TLAModel(named: "NestedAdditionOverflow")
struct NestedAdditionOverflowModel {
    private(set) var count = 9_223_372_036_854_775_806

    @Process("algorithm", label: "NestedAdditionOverflow")
    private static func run() async throws {
        try await advance()
    }

    @Step private mutating func advance() { count = (count + 1) + 1 }
}

/// The choice reads the value the step wrote before it, so only 2 passes the guard.
@TLAModel(named: "OrderedGuard")
struct OrderedGuardModel {
    private(set) var value = 0
    private(set) var copied = 0

    @Action mutating func choose() throws {
        value = 1
        let candidate = try oneOf(1...2)
        try require(candidate > value)
        value = candidate
        copied = value
    }
}

/// The guard reads the value the step wrote before it, so the step never runs.
@TLAModel(named: "OrderedBlocked")
struct OrderedBlockedModel {
    private(set) var value = 0

    @Action mutating func advance() throws {
        value = 1
        try require(value == 0)
        value = 2
    }
}

/// The assertion reads the value the turn wrote before it.
@TLAModel(named: "OrderedAssertion")
struct OrderedAssertionModel {
    private(set) var value = 0

    @Process("orderedAssertion", label: "OrderedAssertion")
    private static func run() async throws {
        try await advance()
    }

    @Step private mutating func advance() {
        value = 1
        assert(value == 1)
    }
}

/// The assertion fails in the first turn: Swift stops the process there.
@TLAModel(named: "FailingAssertion")
struct FailingAssertionModel {
    private(set) var value = 0

    @Process("algorithm", label: "Check")
    private static func run() async throws {
        try await check()
    }

    @Step private func check() {
        assert(value == 1)
    }
}

/// A `let` keeps the value it read, and an inner `let` built from it keeps its own.
@TLAModel(named: "SavedStepValue")
struct SavedStepValueModel {
    private(set) var count = 1
    private(set) var copied = 0

    @Action mutating func advance() {
        count = 2
        let saved = count
        count = 3
        if count == 3 {
            let incremented = saved + 1
            count = 4
            copied = incremented
        } else {
            copied = -1
        }
        assert(saved == 2)
    }
}
