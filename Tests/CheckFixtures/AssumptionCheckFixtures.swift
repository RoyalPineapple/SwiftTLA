import SwiftTLA
import SwiftTLAMacros

/// At `i == n` the inner range is `(n + 1)...n`, which Swift traps on. TLA+ reads `(n + 1)..n` as empty, so a check
/// that runs a copy of the formula instead of this getter says the assumption holds.
@TLAModel
struct RangeTrap {
    @TLAName("N") let n: Int
    @Assumption var ok: Bool {
        (1...n).allSatisfy { i in ((i + 1)...n).allSatisfy { _ in true } }
    }
}

/// Two assumptions, checked in order: a configuration that breaks the first never runs the second.
@TLAModel
struct OrderedLimits {
    let low: Int
    let high: Int
    @Assumption var lowIsPositive: Bool { low > 0 }
    @Assumption var ordered: Bool { low <= high }
}
