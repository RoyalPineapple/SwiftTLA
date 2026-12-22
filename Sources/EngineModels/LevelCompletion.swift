import SwiftTLA
import SwiftTLAMacros

/// Two simultaneous expansions at the same depth, with one state slot left.
/// The workers' numbers are the order of their source states in the frontier.
/// A provisional reservation records who got there first. Both arrivals must
/// finish their checks before the search publishes a predecessor or a failure.
@Fair
@TLAModel
struct LevelCompletion {
    private(set) var targets: [Int] = [0, 0]
    private(set) var firstWriter: [Int] = [0, 0]
    private(set) var returned: [Bool] = [false, false]
    private(set) var failed: [Bool] = [false, false]
    private(set) var published = false
    private(set) var winner = 0
    private(set) var parent = 0
    private(set) var edges = 0
    private(set) var limited = false

    @Action mutating func reserve(@In([1, 2]) source: Int, @In([1, 2]) target: Int) throws {
        try #when(targets[source - 1] == 0)
        targets[source - 1] = target
        if firstWriter[target - 1] == 0 { firstWriter[target - 1] = source }
    }

    @Action mutating func complete(@In([1, 2]) source: Int, @In([false, true]) violation: Bool) throws {
        try #when(targets[source - 1] != 0 && !returned[source - 1])
        failed[source - 1] = violation
        returned[source - 1] = true
    }

    @Action mutating func publish() throws {
        try #when(!published && returned[0] && returned[1])
        published = true
        if failed[0] || failed[1] {
            winner = failed[0] ? 1 : 2
        } else {
            parent = 1
            limited = targets[0] != targets[1]
            edges = limited ? 1 : 2
        }
    }

    @Invariant var noEarlyPublication: Bool {
        !published || (returned[0] && returned[1])
    }

    @Invariant var earliestFailureWins: Bool {
        !published || ((winner == 1) == failed[0] && (winner == 2) == (!failed[0] && failed[1]))
    }

    @Invariant var sharedTargetKeepsBothEdges: Bool {
        !published || failed[0] || failed[1] || targets[0] != targets[1]
            || (parent == 1 && edges == 2 && !limited)
    }

    @Invariant var distinctTargetsExhaustOneSlot: Bool {
        !published || failed[0] || failed[1] || targets[0] == targets[1]
            || (parent == 1 && edges == 1 && limited)
    }

    @Reachable var laterSourceReservedFirst: Bool {
        published && targets[0] == 1 && targets[1] == 1 && firstWriter[0] == 2 && parent == 1
    }

    @Temporal var eventuallyPublished: TemporalProperty { .eventually(published) }
}
