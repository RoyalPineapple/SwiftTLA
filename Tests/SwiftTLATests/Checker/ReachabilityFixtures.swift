import SwiftTLA
import SwiftTLAMacros

/// The counter stops at 2; the constraint can cut the search earlier, so a goal can match at its boundary.
@TLAModel
struct ReachabilityCounter {
    @TLADomain(IntRange(0, through: 3)) let target: Int
    @TLADomain(IntRange(1, through: 2)) let exploredThrough: Int

    private(set) var count: Int = 0

    @Action mutating func advance() throws {
        try require(count < 2)
        count += 1
    }

    @Constraint var explored: Bool { count <= exploredThrough }

    @TLAName("Bounded") @Invariant var bounded: Bool { count <= 2 }
    @TLAName("Target") @Reachable var reachesTarget: Bool { count == target }
}
