// A replicated log coordinates checkpoint leases. A second configuration deliberately replaces a lease too soon.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/CheckpointCoordination/CheckpointCoordination.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "MCCheckpointCoordination")
package struct CheckpointCoordinationModel {
    package enum Member: CaseIterable {
        case n1, n2, n3
        @TLAName("NoNode") case noNode
        package static var defaultValue: Self { .noNode }
    }

    package enum EmptyLease: CaseIterable {
        @TLAName("NoCheckpointLease") case none
    }

    package struct CheckpointLease: Hashable, Sendable {
        package let node: Member
        package let counter: Int
    }
    package struct LogCheckpoint: Hashable, Sendable {
        package let log: [Member]
        package let counter: Int
    }
    package typealias Lease = OneOf<CheckpointLease, EmptyLease>
    package typealias Link = Pair<Member, Member>
    @TLAName("Node") @TLADomain(Set<Set<Member>>([[.n1, .n2, .n3]])) package let node: Set<Member>
    @TLAName("Majority") package let majority: Int
    @TLAName("MaxLog") package let maxLog: Int
    @TLAName("MaxNat") package let maxNat: Int
    package let incorrectlyReplaceLeaderLease: Bool

    @TLAName("IsNodeUp") private(set) package var isNodeUp: [Member: Bool]
    @TLAName("NetworkPath") private(set) package var networkPath: [Link: Bool]
    @TLAName("Leader") private(set) package var leader: Member = .noNode
    @TLAName("ReplicatedLog") private(set) package var replicatedLog: [Member: [Member]]
    @TLAName("ExecutionCounter") private(set) package var executionCounter: [Member: Int]
    @TLAName("LastVotePayload") private(set) package var lastVotePayload: [Member: Int]
    @TLAName("CurrentLease") private(set) package var currentLease: [Member: Lease]
    @TLAName("CanTakeCheckpoint") private(set) package var canTakeCheckpoint: [Member: Bool]
    @TLAName("IsTakingCheckpoint") private(set) package var isTakingCheckpoint: [Member: Bool]
    @TLAName("TimeoutCounter") private(set) package var timeoutCounter = 1
    @TLAName("LatestCheckpoint") private(set) package var latestCheckpoint: LogCheckpoint

    static let noLease: Lease = Lease.second(EmptyLease.none)

    var links: Set<Link> { Self.allLinks(node) }
    var indices: ClosedRange<Int> { 1...maxLog }
    static func directedPaths(_ links: Set<Link>, _ isNodeUp: [Member: Bool], _ networkPath: [Link: Bool]) -> [Link: Bool] {
        Dictionary(uniqueKeysWithValues: links.map { link in
            (link, isNodeUp[link.first]! && isNodeUp[link.second]! && networkPath[link]!)
        })
    }

    static func reciprocalPaths(_ links: Set<Link>, _ oneWay: [Link: Bool]) -> [Link: Bool] {
        Dictionary(uniqueKeysWithValues: links.map { link in
            (link, oneWay[link]! && oneWay[Pair(first: link.second, second: link.first)]!)
        })
    }

    static func quorumAvailability(_ node: Set<Member>, _ isNodeUp: [Member: Bool], _ connected: [Link: Bool], _ majority: Int)
        -> [Member: Bool] {
        Dictionary(uniqueKeysWithValues: node.map { leader in
            (leader, isNodeUp[leader]! && node.filter { n in connected[Pair(first: leader, second: n)]! }.count >= majority)
        })
    }

    var oneWay: [Link: Bool] { Self.directedPaths(links, isNodeUp, networkPath) }
    var connected: [Link: Bool] { Self.reciprocalPaths(links, oneWay) }
    var quorum: [Member: Bool] { Self.quorumAvailability(node, isNodeUp, connected, majority) }
    var openIndices: Set<Int> {
        Set(indices.filter { index in node.allSatisfy { n in
            index > replicatedLog[n]!.count || replicatedLog[n]![index - 1] == .noNode
        } })
    }
    var firstOpen: Int { openIndices.first(where: { i in openIndices.allSatisfy { other in i <= other } })! }
    var logValues: Set<Member> { node.union(Set([Member.noNode])) }

    init(node: Set<Member>, majority: Int, maxLog: Int, maxNat: Int, incorrectlyReplaceLeaderLease: Bool) {
        self.node = node
        self.majority = majority
        self.maxLog = maxLog
        self.maxNat = maxNat
        self.incorrectlyReplaceLeaderLease = incorrectlyReplaceLeaderLease
        isNodeUp = Dictionary(uniqueKeysWithValues: node.map { n in (n, true) })
        networkPath = Dictionary(uniqueKeysWithValues: Self.allLinks(node).map { link in (link, true) })
        replicatedLog = Dictionary(uniqueKeysWithValues: node.map { n in (n, Array(repeating: Member.noNode, count: maxLog)) })
        executionCounter = Dictionary(uniqueKeysWithValues: node.map { n in (n, 1) })
        lastVotePayload = Dictionary(uniqueKeysWithValues: node.map { n in (n, 1) })
        currentLease = Dictionary(uniqueKeysWithValues: node.map { n in (n, Self.noLease) })
        canTakeCheckpoint = Dictionary(uniqueKeysWithValues: node.map { n in (n, false) })
        isTakingCheckpoint = Dictionary(uniqueKeysWithValues: node.map { n in (n, false) })
        latestCheckpoint = LogCheckpoint(log: Array(repeating: Member.noNode, count: maxLog), counter: 1)
    }

    static func allLinks(_ members: Set<Member>) -> Set<Link> {
        Set(members.flatMap { src in members.map { dst in Pair(first: src, second: dst) } })
    }

    @TLAName("NodeFailure") @Action mutating func nodeFailure(@In(\Self.node) n: Member) {
        isNodeUp[n] = false
        if n == leader { leader = .noNode }
        executionCounter[n] = 1
        lastVotePayload[n] = 1
        currentLease[n] = Self.noLease
        canTakeCheckpoint[n] = false
        isTakingCheckpoint[n] = false
    }

    @Fair(.each) @TLAName("NodeRecovery") @Action mutating func nodeRecovery(@In(\Self.node) n: Member) throws {
        try require(!isNodeUp[n]!)
        isNodeUp[n] = true
        let saved = latestCheckpoint.log.prefix(length: latestCheckpoint.counter - 1)
        let remaining = replicatedLog[n]!.count < latestCheckpoint.counter ? 0
            : replicatedLog[n]!.count - latestCheckpoint.counter + 1
        replicatedLog[n] = saved + (1...remaining).map { i in replicatedLog[n]![latestCheckpoint.counter + i - 2] }
        executionCounter[n] = latestCheckpoint.counter
        lastVotePayload[n] = 1
        currentLease[n] = Self.noLease
        canTakeCheckpoint[n] = false
        isTakingCheckpoint[n] = false
    }

    @TLAName("NetworkFailure") @Action mutating func networkFailure(@In(\Self.node) src: Member, @In(\Self.node) dst: Member) throws {
        try require(src != dst)
        networkPath[Pair(first: src, second: dst)] = false
    }

    @Fair(.each) @TLAName("NetworkRecovery") @Action
    mutating func networkRecovery(@In(\Self.node) src: Member, @In(\Self.node) dst: Member) {
        networkPath[Pair(first: src, second: dst)] = true
    }

    @Fair(.strong, .each) @TLAName("StartCheckpoint") @Action mutating func start(@In(\Self.node) n: Member) throws {
        try require(canTakeCheckpoint[n]!)
        isTakingCheckpoint[n] = true
    }

    @Fair(.strong, .each) @TLAName("ElectLeader") @Action mutating func electLeader(@In(\Self.node) n: Member) throws {
        try require(leader == .noNode && isNodeUp[n]! && !isTakingCheckpoint[n]! && quorum[n]!)
        try require(executionCounter[n]! == firstOpen)
        leader = n
        canTakeCheckpoint[n] = false
    }

    @Fair(.strong, .each) @TLAName("SendReplicatedRequest") @Action mutating func send(@In(\Self.node) prospect: Member) throws {
        try require(leader != .noNode && quorum[leader]! && leader != prospect && connected[Pair(first: leader, second: prospect)]!)
        let lease = currentLease[leader]!
        try require(lease == Self.noLease || lease.firstValue!.counter < timeoutCounter
            || (connected[Pair(first: leader, second: lease.firstValue!.node)]!
                && lease.firstValue!.counter < lastVotePayload[lease.firstValue!.node]!)
            || (incorrectlyReplaceLeaderLease && lease.firstValue!.node == leader))
        let index = firstOpen
        replicatedLog = Dictionary(uniqueKeysWithValues: node.map { n in
            (n, oneWay[Pair(first: leader, second: n)]! ? (1...maxLog).map { i in
                i == index ? prospect : (i <= replicatedLog[n]!.count ? replicatedLog[n]![i - 1] : Member.noNode)
            } : replicatedLog[n]!)
        })
        currentLease[leader] = Lease.first(CheckpointLease(node: prospect, counter: index))
    }

    @Fair(.strong, .each) @TLAName("PropagateReplicatedRequest") @Action
    mutating func propagate(@In(\Self.node) src: Member, @In(\Self.node) dst: Member) throws {
        try require(oneWay[Pair(first: src, second: dst)]!)
        replicatedLog[dst] = (1...maxLog).map { i in
            i <= replicatedLog[dst]!.count && replicatedLog[dst]![i - 1] != .noNode
                ? replicatedLog[dst]![i - 1] : (i <= replicatedLog[src]!.count ? replicatedLog[src]![i - 1] : Member.noNode)
        }
    }

    @Fair(.strong, .each) @TLAName("ProcessReplicatedRequest") @Action mutating func process(@In(\Self.node) n: Member) throws {
        try require(isNodeUp[n]! && !isTakingCheckpoint[n]!)
        let i = executionCounter[n]!
        try require(i >= 1 && i <= replicatedLog[n]!.count && replicatedLog[n]![i - 1] != .noNode)
        let request = replicatedLog[n]![i - 1]
        canTakeCheckpoint[n] = leader != n && n == request && i >= timeoutCounter
        if n != leader {
            currentLease[n] = i < timeoutCounter ? Self.noLease : Lease.first(CheckpointLease(node: request, counter: i))
        }
        executionCounter[n] = i + 1
    }

    @Fair(.strong, .each) @TLAName("FinishCheckpoint") @Action mutating func finish(@In(\Self.node) n: Member) throws {
        try require(isTakingCheckpoint[n]!)
        lastVotePayload[n] = executionCounter[n]!
        currentLease[n] = Self.noLease
        canTakeCheckpoint[n] = false
        isTakingCheckpoint[n] = false
        latestCheckpoint = LogCheckpoint(log: replicatedLog[n]!.prefix(length: executionCounter[n]! - 1), counter: executionCounter[n]!)
    }

    @TLAName("TriggerTimeout") @Action mutating func timeout() throws {
        try require(node.contains { n in
            timeoutCounter >= 1 && timeoutCounter <= replicatedLog[n]!.count && replicatedLog[n]![timeoutCounter - 1] != .noNode
        })
        canTakeCheckpoint = Dictionary(uniqueKeysWithValues: node.map { n in
            (n, canTakeCheckpoint[n]! && currentLease[n]!.firstValue!.counter > timeoutCounter)
        })
        isTakingCheckpoint = Dictionary(uniqueKeysWithValues: node.map { n in
            (n, isTakingCheckpoint[n]! && currentLease[n]!.firstValue!.counter > timeoutCounter)
        })
        timeoutCounter += 1
    }

    @Constraint var remainingLogSpace: Bool { !openIndices.isEmpty }
    @TLAName("NodeSymmetry") @Symmetry var nodeSymmetry: Set<Member> { node }

    @TLAName("TypeInvariant") @Invariant var typeInvariant: Bool {
        Set(isNodeUp.keys) == node && Set(networkPath.keys) == links && logValues.contains(leader)
            && Set(replicatedLog.keys) == node && node.allSatisfy { n in Array.all(of: logValues).contains(replicatedLog[n]!) }
            && Dictionary.all(from: node, to: indices).contains(executionCounter)
            && Dictionary.all(from: node, to: indices).contains(lastVotePayload)
            && Set(currentLease.keys) == node && node.allSatisfy { n in
                currentLease[n]! == Self.noLease || (node.contains(currentLease[n]!.firstValue!.node)
                    && indices.contains(currentLease[n]!.firstValue!.counter))
            }
            && Set(canTakeCheckpoint.keys) == node && Set(isTakingCheckpoint.keys) == node
            && indices.contains(timeoutCounter) && indices.contains(latestCheckpoint.counter)
            && Array.all(of: logValues).contains(latestCheckpoint.log)
    }

    @TLAName("SafetyInvariant") @Invariant var safetyInvariant: Bool {
        (leader == .noNode || (!canTakeCheckpoint[leader]! && !isTakingCheckpoint[leader]!
            && node.allSatisfy { n in
                (!canTakeCheckpoint[n]! && !isTakingCheckpoint[n]!)
                    || (currentLease[leader]! != Self.noLease && currentLease[leader]!.firstValue!.node == n)
            }))
            && node.filter { n in canTakeCheckpoint[n]! }.count <= 1
            && node.filter { n in isTakingCheckpoint[n]! }.count <= 1
            && node.allSatisfy { n in
                (!isTakingCheckpoint[n]! || canTakeCheckpoint[n]!)
                    && (!canTakeCheckpoint[n]! || (currentLease[n]! != Self.noLease
                        && currentLease[n]!.firstValue!.node == n && currentLease[n]!.firstValue!.counter >= timeoutCounter))
            }
            && indices.allSatisfy { i in node.allSatisfy { a in node.allSatisfy { b in
                i > replicatedLog[a]!.count || i > replicatedLog[b]!.count || replicatedLog[a]![i - 1] == .noNode
                    || replicatedLog[b]![i - 1] == .noNode || replicatedLog[a]![i - 1] == replicatedLog[b]![i - 1]
            } } }
    }
}

package enum CheckpointCoordinationChecks {
    package typealias Run = CheckpointCoordinationModel.Machine.ValidationScenario

    package static var upstream: Run {
        get throws {
            try .run("Upstream",
                     configuration: .init(node: [.n1, .n2, .n3], majority: 2, maxLog: 3, maxNat: 5, incorrectlyReplaceLeaderLease: false),
                     checking: [.TypeInvariant, .SafetyInvariant],
                     symmetry: .NodeSymmetry)
        }
    }

    package static var incorrectLease: Run {
        get throws {
            try .run("IncorrectLease",
                     configuration: .init(node: [.n1, .n2, .n3], majority: 2, maxLog: 3, maxNat: 5, incorrectlyReplaceLeaderLease: true),
                     checking: [.TypeInvariant],
                     expectingViolations: [.SafetyInvariant],
                     symmetry: .NodeSymmetry)
        }
    }

    package static var scenarios: [Run] { get throws { try [upstream, incorrectLease] } }
}
