import SwiftTLA
import SwiftTLAMacros

/// Each turn picks the least member of {1, 2, 3} above the current position, so the position climbs to 3. At 3 no
/// member is above it, and the pick stops the process.
@TLAModel
struct IncreasingSelection {
    @TLAName("position") private(set) var cursor: Int = 0

    @TLAName("increasingSelection") @Process
    private static func run() async throws {
        while true {
            try await advance()
        }
    }

    @Step private mutating func advance() {
        cursor = #choose(from: Set<Int>([1, 2, 3])) { $0 > cursor }
    }
}

/// No member passes the test, so the one turn stops the process.
@TLAModel
struct ClosedMissingSelection {
    @TLAName("position") private(set) var cursor: Int = 0

    @TLAName("closedMissingSelection") @Process
    private static func run() async throws {
        try await advance()
    }

    @Step private mutating func advance() {
        cursor = #choose(from: Set<Int>([1])) { _ in false }
    }
}

@TLAModel
struct MissingStringSelection {
    private(set) var selected: FormalString = "none"

    @TLAName("missingStringSelection") @Process
    private static func run() async throws {
        try await select()
    }

    @Step private mutating func select() {
        selected = #choose(from: Set<FormalString>(["alpha"])) { _ in false }
    }
}

@TLAModel
struct NestedMissingSelection {
    @TLAName("position") private(set) var cursor: Int = 0

    @TLAName("nestedMissingSelection") @Process
    private static func run() async throws {
        try await advance()
    }

    @Step private mutating func advance() {
        cursor = #choose(from: Set<Int>([1])) { _ in false } + 1
    }
}

@TLAModel
struct AggregateMissingSelection {
    private(set) var selected: [Int] = []

    @Action mutating func select() {
        selected = [#choose(from: Set<Int>([1])) { _ in false }, 0]
    }
}

/// The pick succeeds with `Int.max`; the addition after it overflows and stops the process.
@TLAModel
struct NestedOverflowSelection {
    @TLAName("position") private(set) var cursor: Int = 0

    @TLAName("nestedOverflowSelection") @Process
    private static func run() async throws {
        try await advance()
    }

    @Step private mutating func advance() {
        cursor = #choose(from: Set<Int>([9_223_372_036_854_775_807])) { _ in true } + 1
    }
}

@TLAModel
struct BooleanSelection {
    private(set) var flag: Bool = true

    @TLAName("booleanSelection") @Process
    private static func run() async throws {
        try await select()
    }

    @Step private mutating func select() {
        flag = #choose(from: Set<Bool>([true, false])) { _ in true }
    }
}

@TLAModel
struct EnumSelection {
    enum Mode: String, CaseIterable, FiniteTLAValueDomain {
        case zed, alpha
        static var defaultValue: Self { .zed }
        static let finiteValues = allCases
    }

    private(set) var selected: Mode = .zed

    @TLAName("enumSelection") @Process
    private static func run() async throws {
        try await select()
    }

    @Step private mutating func select() {
        selected = #choose(from: Set<Mode>([Mode.zed, Mode.alpha])) { _ in true }
    }
}

@TLAModel
struct StringSelection {
    private(set) var selected: FormalString = "zed"

    @TLAName("stringSelection") @Process
    private static func run() async throws {
        try await select()
    }

    @Step private mutating func select() {
        selected = #choose(from: Set<FormalString>(["zed", "alpha"])) { _ in true }
    }
}

@TLAModel
struct CanonicalUnicodeStringSelection {
    private(set) var selected: FormalString = "é"

    @TLAName("canonicalUnicodeStringSelection") @Process
    private static func run() async throws {
        try await select()
    }

    @Step private mutating func select() {
        selected = #choose(from: Set<FormalString>(["é", "z"])) { _ in true }
    }
}

@TLAModel
struct StateDependentUnicodeStringSelection {
    private(set) var candidates: Set<FormalString> = Set<FormalString>(["é", "z"])
    private(set) var selected: FormalString = "é"

    @Action mutating func select() {
        selected = #choose(from: candidates) { _ in true }
    }
}

@TLAModel
struct SequenceSelection {
    private(set) var selected: [Int] = [2]

    @TLAName("sequenceSelection") @Process
    private static func run() async throws {
        try await select()
    }

    @Step private mutating func select() {
        selected = #choose(from: Set<[Int]>([[2], [1, 0], [1]])) { _ in true }
    }
}

/// Only the start with `attempt` set reaches the pick that finds no member.
@TLAModel
struct ConditionalSelectionFailure {
    private(set) var attempt: Bool = #anyOf([false, true])
    private(set) var selected: Int = 0

    @TLAName("conditionalSelectionFailure") @Process
    private static func run() async throws {
        try await select()
    }

    @Step private mutating func select() {
        if attempt {
            selected = #choose(from: Set<Int>([1])) { _ in false }
        } else {
            selected = 2
        }
    }
}

/// The condition itself is a pick that finds no member.
@TLAModel
struct ConditionalChoiceConditionFailure {
    private(set) var selected: Int = 0

    @TLAName("conditionalChoiceConditionFailure") @Process
    private static func run() async throws {
        try await select()
    }

    @Step private mutating func select() {
        if (#choose(from: Set<Bool>([true])) { _ in false }) {
            selected = 1
        } else {
            selected = 2
        }
    }
}

@TLAModel
struct DynamicSequenceSelection {
    private(set) var candidates: Set<[Int]> = Set<[Int]>([[2], [1, 0], [1]])
    private(set) var selected: [Int] = [2]

    @TLAName("dynamicSequenceSelection") @Process
    private static func run() async throws {
        try await select()
    }

    @Step private mutating func select() {
        selected = #choose(from: candidates) { _ in true }
    }
}

@TLAModel
struct DynamicBooleanSequenceSelection {
    private(set) var candidates: Set<[Bool]> = Set<[Bool]>([[true], [false, true], [false]])
    private(set) var selected: [Bool] = [true]

    @TLAName("dynamicBooleanSequenceSelection") @Process
    private static func run() async throws {
        try await select()
    }

    @Step private mutating func select() {
        selected = #choose(from: candidates) { _ in true }
    }
}
