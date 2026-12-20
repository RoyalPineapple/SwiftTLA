import SwiftTLA
import SwiftTLAMacros

/// Counts finite domains, determines when they fit within a limit, and supplies rules for enumeration and sampling.
///
/// ## Why this matters
///
/// A Cartesian product contains every ordered combination of elements from several domains.
/// For example, three choices of Boolean values form eight possible triples. A power set has the same structure because each element is either present or absent.
/// The total number of values can be too large for a Swift `Int` or the available memory, even when each individual domain is small.
///
/// This model supplies generated helpers to `NativeMachineOperations.swift`, which constructs the actual sets, ranges, function sets and samples.
/// Production product traversal uses `ChoiceEnumeration.forEachCombination`, whose last dimension changes fastest. This model checks the cardinality, numbering and selection policy independently.
///
/// ## Configuration and cardinality
///
/// `dimensions` counts the coordinates of a product. `radix` is the number of possible values at each coordinate.
/// `bound` is the maximum permitted count. `requested` is the number of distinct results to sample. `sample` selects the sampling mode for the model check.
/// All coordinates and ranks begin at zero.
///
/// `cardinality` calculates the product of `dimensions` copies of `radix`. Zero dimensions contain one empty point. A zero radix with positive dimensions gives an empty domain.
/// A radix of one gives one point at any number of dimensions. These special cases avoid division by zero and needless recursive multiplication.
/// For a larger radix, `product` checks `partial > limit / radix` before it multiplies.
/// A result of `-1` means that the cardinality exceeds the limit, including a mathematical result outside the integer range.
///
/// `digits` converts a rank into a fixed-length list of base-`radix` digits, with the least significant digit first. `rank(of:radix:from:)` performs the inverse.
/// A power-set selection uses the same binary representation. `includedIndices` adapts a choice script to the required member order.
///
/// ## Enumeration and sampling
///
/// The model check configuration requires a representable product. `begin` selects enumeration or sampling according to the requested count and cardinality.
/// `enumerate` inserts the point for the current rank and advances `rank`. `finishEnumeration` ends after the final point.
/// If a proper sample is required, `draw` can choose any available rank that the sample has not yet selected. It inserts that rank into `picked`.
/// `finishSample` ends when the requested number of distinct ranks exists. The runtime supplies randomness and constructs concrete values from those selections.
/// The model also supplies helpers for subset counts, valid sample requests, empty sequence domains, and whether an integer range is empty, finite or too large.
///
/// ## What the model checks
///
/// The invariants check that ranks and points agree, that each point belongs to the domain, and that no point appears twice.
/// Enumeration completeness also has an independent proof criterion. The set contains the origin (all coordinates zero) and remains closed under replacing any single coordinate with any value in its domain.
/// This criterion establishes the full Cartesian product without relying exclusively on the count or rank algorithm. The empty domain has no points.
/// Sampling requires distinct ranks and the requested cardinality up to the number available. It makes no claim about the probability distribution of random draws.
/// `terminates` requires the finite enumeration or sampling run to end under `@Fair`.
@Fair
@TLAModel
package struct FiniteDomainOperations {
    package enum Sampling: String, CaseIterable, Sendable {
        case empty, enumerate, draw
    }
    package enum RangeDisposition: String, CaseIterable, Sendable {
        case empty, finite, overflow
    }
    package enum Phase: String, CaseIterable, Sendable {
        case start, enumerating, sampling, done
    }

    let dimensions: Int
    let radix: Int
    let bound: Int
    let requested: Int
    let sample: Bool

    private(set) var phase: Phase = .start
    private(set) var rank: Int = 0
    private(set) var points: Set<[Int]> = []
    private(set) var picked: Set<Int> = []

    @Assumption var validConfiguration: Bool {
        dimensions >= 0 && radix >= 0 && bound >= 1 && requested >= 0 && cardinality >= 0
    }

    /// The number of points, or -1 if greater than `limit` (including a number that cannot fit in a Swift Int).
    static func cardinality(dimensions: Int, radix: Int, limit: Int) -> Int {
        dimensions == 0 ? (limit >= 1 ? 1 : -1)
            : (radix == 0 ? 0 : (radix == 1 ? (limit >= 1 ? 1 : -1)
                : product(remaining: dimensions, radix: radix, partial: 1, limit: limit)))
    }

    static func product(remaining: Int, radix: Int, partial: Int, limit: Int) -> Int {
        remaining == 0 ? partial : (partial > limit / radix ? -1
            : product(remaining: remaining - 1, radix: radix, partial: partial * radix, limit: limit))
    }

    /// A rank in a nonempty product, from zero, written with the given number of digits, least significant first.
    static func digits(rank: Int, dimensions: Int, radix: Int) -> [Int] {
        dimensions == 0 ? [] : (radix == 1 ? Array(repeating: 0, count: dimensions)
            : [rank % radix] + digits(rank: rank / radix, dimensions: dimensions - 1, radix: radix))
    }

    /// The inverse of `digits`, for a representable product.
    static func rank(of digits: [Int], radix: Int, from: Int) -> Int {
        from == digits.count ? 0 : digits[from] + radix * rank(of: digits, radix: radix, from: from + 1)
    }

    /// The mixed-radix odometer changes its last digit fastest. Power-set rank changes its first member fastest,
    /// so interpret the binary script in reverse while keeping the selected members in their original order.
    static func includedIndices(script: [Int]) -> [Int] {
        (0..<script.count).map { index in index }.filter { index in script[script.count - index - 1] == 1 }
    }

    /// A negative request is invalid; a nonnegative one may sample up to that many distinct members.
    static func validRequest(_ requested: Int) -> Bool { requested >= 0 }
    static func sampling(requested: Int, cardinality: Int) -> Sampling {
        requested == 0 || cardinality == 0 ? Sampling.empty
            : (cardinality >= 0 && cardinality <= requested ? Sampling.enumerate : Sampling.draw)
    }
    static func needsSample(requested: Int, picked: Int) -> Bool { picked < requested }
    static func canEnumerateSequences(empty: Bool) -> Bool { empty }
    static func subsetCount(requested: Int, available: Int) -> Int { requested < available ? requested : available }

    /// The inclusive range uses at most `maximum` members. Crossing zero is measured without subtracting from
    /// the lower bound (which could overflow even when testing a range that must be refused).
    static func rangeDisposition(lower: Int, upper: Int, maximum: Int) -> RangeDisposition {
        let fits = lower <= upper && (lower < 0 && upper >= 0 ? upper < maximum + lower : upper - lower < maximum)
        return lower > upper ? RangeDisposition.empty : (fits ? RangeDisposition.finite : RangeDisposition.overflow)
    }

    var cardinality: Int { Self.cardinality(dimensions: dimensions, radix: radix, limit: bound) }
    var availableRanks: Set<Int> { Set((0..<cardinality).map { value in value }) }

    @Action mutating func begin() throws {
        try #when(phase == .start)
        let plan = Self.sampling(requested: requested, cardinality: cardinality)
        phase = !sample ? Phase.enumerating : (plan == Sampling.empty ? Phase.done
            : (plan == Sampling.enumerate ? Phase.enumerating : Phase.sampling))
    }

    @Action mutating func enumerate() throws {
        try #when(phase == .enumerating && rank < cardinality)
        points.insert(Self.digits(rank: rank, dimensions: dimensions, radix: radix))
        rank += 1
    }

    @Action mutating func finishEnumeration() throws {
        try #when(phase == .enumerating && rank == cardinality)
        phase = .done
    }

    @Action mutating func draw(@In(\Self.availableRanks) choice: Int) throws {
        try #when(phase == .sampling && Self.needsSample(requested: requested, picked: picked.count))
        try #when(!picked.contains(choice))
        picked.insert(choice)
    }

    @Action mutating func finishSample() throws {
        try #when(phase == .sampling && !Self.needsSample(requested: requested, picked: picked.count))
        phase = .done
    }

    // swiftlint:disable:next identifier_name
    @Action mutating func Terminating() throws { try #when(phase == .done) }

    @Invariant var enumerationHasNoDuplicates: Bool { points.count == rank }
    @Invariant var everyPointInDomain: Bool {
        points.allSatisfy { point in point.count == dimensions && point.allSatisfy { digit in digit >= 0 && digit < radix } }
    }
    @Invariant var ranksAndPointsAgree: Bool {
        rank >= 0 && rank <= cardinality
            && (0..<rank).allSatisfy { visited in points.contains(Self.digits(rank: visited, dimensions: dimensions, radix: radix)) }
            && points.allSatisfy { point in Self.rank(of: point, radix: radix, from: 0) < rank }
    }
    @Invariant var completedEnumerationHasEveryPoint: Bool {
        // An in-domain set containing the origin and closed under changing any single coordinate contains
        // the entire Cartesian product. This checks completeness independently of the rank/count algorithm.
        phase != .done || (sample && requested < cardinality) || (dimensions > 0 && radix == 0 ? points.isEmpty
            : points.contains(Array(repeating: 0, count: dimensions)) && points.allSatisfy { point in
                (0..<dimensions).allSatisfy { index in
                    (0..<radix).allSatisfy { digit in
                        points.contains((0..<dimensions).map { coordinate in coordinate == index ? digit : point[coordinate] })
                    }
                }
            })
    }
    @Invariant var sampleContainsDistinctRanks: Bool {
        picked.count <= requested && picked.isSubset(of: availableRanks)
            && (picked.isEmpty || points.isEmpty)
    }
    @Invariant var sampleHasRequestedCardinality: Bool {
        phase != .done || !sample || points.count + picked.count == (requested < cardinality ? requested : cardinality)
    }
    @Temporal var terminates: TemporalProperty { .eventually(phase == .done) }
}
