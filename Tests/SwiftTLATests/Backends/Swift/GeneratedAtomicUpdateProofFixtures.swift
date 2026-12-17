import SwiftTLA
import SwiftTLAMacros

/// An action's statements run in order, so `second` copies the `first` the step has just written.
@TLAModel
struct GeneratedAtomicCopyProofModel {
    var first: Int = 0
    var second: Int = 1

    @Action("copy") mutating func copy() {
        first = second
        second = first
    }
}

/// The ordered copy with other field names, so a proof cannot depend on the names.
@TLAModel
struct RenamedAtomicCopyProofModel {
    var left: Int = 0
    var right: Int = 1

    @Action("copy") mutating func copy() {
        left = right
        right = left
    }
}

@TLAModel
struct GeneratedBooleanCaptureProofModel {
    var flag: Bool = false
    var mirror: Bool = true

    @Action("copy") mutating func copy() {
        let captured = mirror
        flag = captured
    }
}

@TLAModel
struct GeneratedBooleanEqualityProofModel {
    var flag: Bool = false
    var mirror: Bool = false

    @Action("compare") mutating func compare() {
        let matches = mirror == flag
        flag = matches
    }
}

/// `left + 1` overflows from the `Int.max` start; the export keeps its guard for that start.
@TLAModel
struct GeneratedCheckedEqualityProofModel {
    var left: Int = anyOf(Set([2, 9_223_372_036_854_775_807]))
    var right: Int = 3
    var matched: Bool = false

    @Action("compare") mutating func compare() {
        let result = left + 1 == right
        matched = result
    }
}

@TLAModel
struct GeneratedPredicateCaptureProofModel {
    var left: Int = 2
    var right: Int = 3
    var matched: Bool = false

    @Action("compare") mutating func compare() {
        let result = !(left < right)
        matched = result
    }
}

@TLAModel
struct GeneratedScalarGuardProofModel {
    var left: Int = anyOf(Set([2, 4]))
    var right: Int = 3
    var advanced: Bool = false

    @Action("advance") mutating func advance() throws {
        try require(left < right)
        advanced = true
    }
}

@TLAModel
struct GeneratedStringGuardProofModel {
    var left: String = anyOf(Set(["alpha", "beta"]))
    var right: String = "alpha"
    var advanced: Bool = false

    @Action("advance") mutating func advance() throws {
        try require((left == right) && (left == "alpha") && (left != "beta"))
        advanced = true
    }
}

/// The first arm writes `count` and `flag`, then overflows: its export records both earlier writes.
@TLAModel
struct GeneratedMixedPrefixOverflowModel {
    var count: Int = 0
    var flag: Bool = false
    var limit: Int = 9_223_372_036_854_775_807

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
