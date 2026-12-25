import SwiftTLA
import SwiftTLAMacros

/// The starts are every pair of a positive member of {0, 1, 2} and a member of 3...4.
@TLAModel
struct CartesianInitialSelection {
    private(set) var left: Int = #anyOf(Set([0, 1, 2]).filter { value in value > 0 })
    private(set) var right: Int = #anyOf(3...4)

    @TLAName("cartesianInitialSelection") @Process
    private static func run() async throws {
        try await advance()
    }

    @Step private mutating func advance() {
        left += right
    }
}

/// No member of {1} is negative, so the model has no start.
@TLAModel
struct EmptyInitialSelection {
    private(set) var count: Int = #anyOf(Set([1]).filter { value in value < 0 })

    @TLAName("emptyInitialSelection") @Process
    private static func run() async throws {
        try await advance()
    }

    @Step private mutating func advance() {
        count += 1
    }
}

/// Both arms write the same value, so the two paths reach one successor.
@TLAModel
struct DuplicateExecutionPaths {
    private(set) var count: Int = 0

    @TLAName("duplicateExecutionPaths") @Process
    private static func run() async throws {
        try await advance()
    }

    @Step private mutating func advance() throws {
        if try #oneOf([true, false]) {
            count = 1
        } else {
            count = 1
        }
    }
}

@TLAModel
struct NestedChoiceExecution {
    private(set) var x: Int = 0
    private(set) var y: Int = 0

    @TLAName("nestedChoiceExecution") @Process
    private static func run() async throws {
        try await choose()
    }

    @Step private mutating func choose() throws {
        try #when(x == 0)
        if try #oneOf([true, false]) {
            let chosen = try #oneOf([2, 3])
            y = chosen
        } else {
            y = 4
        }
        x = 1
    }
}

/// `select` either goes on to `left` or finishes, so its two successors differ only in their control position.
@TLAModel
struct HiddenControlAlternatives {
    private(set) var count: Int = 0

    @TLAName("hiddenControlAlternatives") @Process
    private static func run() async throws {
        if try await select() {
            try await left()
        }
    }

    @Step private func select() throws -> Bool {
        let chosen = try #oneOf([true, false])
        return chosen
    }

    @Step private mutating func left() {
        count = 1
    }
}

/// The one turn adds 1 to `Int.max`: Swift stops the program, and the export keeps its overflow check.
@TLAModel
struct CheckedExecutionOverflow {
    private(set) var count: Int = 9_223_372_036_854_775_807

    @TLAName("checkedExecutionOverflow") @Process
    private static func run() async throws {
        try await advance()
    }

    @Step private mutating func advance() {
        count += 1
    }
}

@TLAModel
struct CheckedSubtractionOverflow {
    private(set) var count: Int = #anyOf(Set([3, 9_223_372_036_854_775_807]))

    @TLAName("algorithm") @Process
    private static func run() async throws {
        try await advance()
    }

    @Step private mutating func advance() {
        count -= -1
    }
}

@TLAModel
struct CheckedSubtractionUnderflow {
    private(set) var count: Int = -9_223_372_036_854_775_807

    @TLAName("algorithm") @Process
    private static func run() async throws {
        try await advance()
    }

    @Step private mutating func advance() {
        count -= 2
    }
}

@TLAModel
struct CheckedNestedNegation {
    private(set) var count: Int = #anyOf(Set([3, -9_223_372_036_854_775_807]))

    @TLAName("algorithm") @Process
    private static func run() async throws {
        try await advance()
    }

    @Step private mutating func advance() {
        count = -(count - 1)
    }
}

@TLAModel
struct CheckedExecutionBeyondTLCIntegerRange {
    private(set) var count: Int = 2_147_483_647

    @TLAName("algorithm") @Process
    private static func run() async throws {
        try await advance()
    }

    @Step private mutating func advance() {
        count += 1
    }
}

@TLAModel
struct ReachableInvariantFailure {
    private(set) var count: Int = 0

    @TLAName("reachableInvariantFailure") @Process
    private static func run() async throws {
        try await advance()
    }

    @Step private mutating func advance() {
        count = 1
    }

    @TLAName("Zero") @Invariant var zero: Bool { count == 0 }
}
