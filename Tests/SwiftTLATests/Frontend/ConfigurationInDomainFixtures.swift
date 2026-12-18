import SwiftTLA
import SwiftTLAMacros

/// Counts up to `route`, a configuration value with its values written `@In(0...2)`.
@TLAModel
struct InRouteCounter {
    @In(0...2) let route: Int
    private(set) var value = 0

    @Action mutating func advance() throws {
        try require(value < route)
        value += 1
    }

    @Invariant var withinRoute: Bool { value <= route }
}

/// `InRouteCounter` with the same values written as a formal set.
@TLAModel
struct FormalDomainRouteCounter {
    @TLADomain(Set<Int>([0, 1, 2])) let route: Int
    private(set) var value = 0

    @Action mutating func advance() throws {
        try require(value < route)
        value += 1
    }

    @Invariant var withinRoute: Bool { value <= route }
}

/// `leader` is one of the configured `nodes`: `@In(\Self.nodes)`.
@TLAModel
struct InLeaderElection {
    let nodes: Set<Int>
    @In(\Self.nodes) let leader: Int
    private(set) var elected = false

    @Action mutating func elect() throws {
        try require(!elected)
        elected = true
    }

    @Invariant var leaderIsANode: Bool { nodes.contains(leader) }
}
