import SwiftTLA
import SwiftTLAMacros

/// An action's statements run in order, so `second` copies the `first` the step has just written.
@TLAModel
struct GeneratedAtomicCopyProofModel {
    private(set) var first: Int = 0
    private(set) var second: Int = 1

    @Action("copy") mutating func copy() {
        first = second
        second = first
    }
}

/// The ordered copy with other field names, so a proof cannot depend on the names.
@TLAModel
struct RenamedAtomicCopyProofModel {
    private(set) var left: Int = 0
    private(set) var right: Int = 1

    @Action("copy") mutating func copy() {
        left = right
        right = left
    }
}

@TLAModel
struct GeneratedBooleanCaptureProofModel {
    private(set) var flag: Bool = false
    private(set) var mirror: Bool = true

    @Action("copy") mutating func copy() {
        let captured = mirror
        flag = captured
    }
}

@TLAModel
struct GeneratedBooleanEqualityProofModel {
    private(set) var flag: Bool = false
    private(set) var mirror: Bool = false

    @Action("compare") mutating func compare() {
        let matches = mirror == flag
        flag = matches
    }
}

/// `left + 1` overflows from the `Int.max` start; the export keeps its guard for that start.
@TLAModel
struct GeneratedCheckedEqualityProofModel {
    private(set) var left: Int = anyOf(Set([2, 9_223_372_036_854_775_807]))
    private(set) var right: Int = 3
    private(set) var matched: Bool = false

    @Action("compare") mutating func compare() {
        let result = left + 1 == right
        matched = result
    }
}

@TLAModel
struct GeneratedPredicateCaptureProofModel {
    private(set) var left: Int = 2
    private(set) var right: Int = 3
    private(set) var matched: Bool = false

    @Action("compare") mutating func compare() {
        let result = !(left < right)
        matched = result
    }
}

@TLAModel
struct GeneratedScalarGuardProofModel {
    private(set) var left: Int = anyOf(Set([2, 4]))
    private(set) var right: Int = 3
    private(set) var advanced: Bool = false

    @Action("advance") mutating func advance() throws {
        try require(left < right)
        advanced = true
    }
}

@TLAModel
struct GeneratedStringGuardProofModel {
    private(set) var left: String = anyOf(Set(["alpha", "beta"]))
    private(set) var right: String = "alpha"
    private(set) var advanced: Bool = false

    @Action("advance") mutating func advance() throws {
        try require((left == right) && (left == "alpha") && (left != "beta"))
        advanced = true
    }
}

/// The first arm writes `count` and `flag`, then overflows: its export records both earlier writes.
@TLAModel
struct GeneratedMixedPrefixOverflowModel {
    private(set) var count: Int = 0
    private(set) var flag: Bool = false
    private(set) var limit: Int = 9_223_372_036_854_775_807

    @Action("choose") mutating func choose() {
        if count < limit {
            count = 7
            flag = true
            count = limit + 1
        } else {
            flag = false
        }
    }
}
