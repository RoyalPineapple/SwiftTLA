// A replicated log coordinates checkpoint leases. A second configuration deliberately replaces a lease too soon.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/CheckpointCoordination/CheckpointCoordination.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("MCCheckpointCoordination") @TLAModel
package struct CheckpointCoordinationModel {
    package enum Member: CaseIterable {
        case n1, n2, n3
        @TLAName("NoNode") case noNode
        package static var defaultValue: Self { .noNode }
    }

    /// A node's checkpoint lease: none, or the node allowed to checkpoint and the log index the lease starts at.
    package enum Lease: Hashable, Sendable {
        @TLAName("NoCheckpointLease") case none
        @TLAName("CheckpointLease") case held(node: Member, counter: Int)
    }

    /// A directed network path between two nodes.
    package struct Link: Hashable, Sendable {
        package let source: Member
        package let destination: Member
    }
    package struct LogCheckpoint: Hashable, Sendable {
        package let log: [Member]
        package let counter: Int
    }
    @TLAName("Node") package let node: Set<Member>
    @TLAName("Majority") package let majority: Int
    @TLAName("MaxLog") package let maxLog: Int
    @TLAName("MaxNat") package let maxNat: Int
    package let incorrectlyReplaceLeaderLease: Bool

    @TLAName("IsNodeUp") private(set) package var isNodeUp: TotalMap<Member, Bool>
    @TLAName("NetworkPath") private(set) package var networkPath: TotalMap<Link, Bool>
    @TLAName("Leader") private(set) package var leader: Member = .noNode
    @TLAName("ReplicatedLog") private(set) package var replicatedLog: TotalMap<Member, [Member]>
    @TLAName("ExecutionCounter") private(set) package var executionCounter: TotalMap<Member, Int>
    @TLAName("LastVotePayload") private(set) package var lastVotePayload: TotalMap<Member, Int>
    @TLAName("CurrentLease") private(set) package var currentLease: TotalMap<Member, Lease>
    @TLAName("CanTakeCheckpoint") private(set) package var canTakeCheckpoint: TotalMap<Member, Bool>
    @TLAName("IsTakingCheckpoint") private(set) package var isTakingCheckpoint: TotalMap<Member, Bool>
    @TLAName("TimeoutCounter") private(set) package var timeoutCounter = 1
    @TLAName("LatestCheckpoint") private(set) package var latestCheckpoint: LogCheckpoint

    var links: Set<Link> { Self.allLinks(node) }
    var indices: ClosedRange<Int> { 1...maxLog }
    static func directedPaths(_ links: Set<Link>, _ isNodeUp: TotalMap<Member, Bool>, _ networkPath: TotalMap<Link, Bool>)
        -> TotalMap<Link, Bool> {
        TotalMap(keys: links) { link in
            isNodeUp[link.source] && isNodeUp[link.destination] && networkPath[link]
        }
    }

    static func reciprocalPaths(_ links: Set<Link>, _ oneWay: TotalMap<Link, Bool>) -> TotalMap<Link, Bool> {
        TotalMap(keys: links) { link in
            oneWay[link] && oneWay[Link(source: link.destination, destination: link.source)]
        }
    }

    static func quorumAvailability(_ node: Set<Member>, _ isNodeUp: TotalMap<Member, Bool>, _ connected: TotalMap<Link, Bool>,
                                   _ majority: Int) -> TotalMap<Member, Bool> {
        TotalMap(keys: node) { leader in
            isNodeUp[leader] && node.filter { n in connected[Link(source: leader, destination: n)] }.count >= majority
        }
    }

    /// Whether `lease` is held by `member`.
    static func isHeld(_ lease: Lease, by member: Member) -> Bool {
        if case .held(member, _) = lease { true } else { false }
    }

    /// The log index a held lease starts at. No lease has none; 0 is below every index.
    static func leaseCounter(_ lease: Lease) -> Int {
        switch lease {
        case .none: 0
        case .held(_, let counter): counter
        }
    }

    var oneWay: TotalMap<Link, Bool> { Self.directedPaths(links, isNodeUp, networkPath) }
    var connected: TotalMap<Link, Bool> { Self.reciprocalPaths(links, oneWay) }
    var quorum: TotalMap<Member, Bool> { Self.quorumAvailability(node, isNodeUp, connected, majority) }
    var openIndices: Set<Int> {
        Set(indices.filter { index in node.allSatisfy { n in
            index > replicatedLog[n].count || replicatedLog[n][index - 1] == .noNode
        } })
    }
    var firstOpen: Int { #choose(from: openIndices) { index in openIndices.allSatisfy { index <= $0 } } }
    var logValues: Set<Member> { node.union([Member.noNode]) }

    init(node: Set<Member>, majority: Int, maxLog: Int, maxNat: Int, incorrectlyReplaceLeaderLease: Bool) {
        self.node = node
        self.majority = majority
        self.maxLog = maxLog
        self.maxNat = maxNat
        self.incorrectlyReplaceLeaderLease = incorrectlyReplaceLeaderLease
        isNodeUp = TotalMap(keys: node, repeating: true)
        networkPath = TotalMap(keys: Self.allLinks(node), repeating: true)
        replicatedLog = TotalMap(keys: node, repeating: Array(repeating: Member.noNode, count: maxLog))
        executionCounter = TotalMap(keys: node, repeating: 1)
        lastVotePayload = TotalMap(keys: node, repeating: 1)
        currentLease = TotalMap(keys: node, repeating: Lease.none)
        canTakeCheckpoint = TotalMap(keys: node, repeating: false)
        isTakingCheckpoint = TotalMap(keys: node, repeating: false)
        latestCheckpoint = LogCheckpoint(log: Array(repeating: Member.noNode, count: maxLog), counter: 1)
    }

    static func allLinks(_ members: Set<Member>) -> Set<Link> {
        Set(members.flatMap { src in members.map { dst in Link(source: src, destination: dst) } })
    }

    @TLAName("NodeFailure") @Action mutating func nodeFailure(@In(\Self.node) n: Member) {
        isNodeUp[n] = false
        if n == leader { leader = .noNode }
        executionCounter[n] = 1
        lastVotePayload[n] = 1
        currentLease[n] = Lease.none
        canTakeCheckpoint[n] = false
        isTakingCheckpoint[n] = false
    }

    @Fair(.each) @TLAName("NodeRecovery") @Action mutating func nodeRecovery(@In(\Self.node) n: Member) throws {
        try #when(!isNodeUp[n])
        isNodeUp[n] = true
        let saved = latestCheckpoint.log.prefix(length: latestCheckpoint.counter - 1)
        let remaining = replicatedLog[n].count < latestCheckpoint.counter ? 0
            : replicatedLog[n].count - latestCheckpoint.counter + 1
        replicatedLog[n] = saved + (1...remaining).map { i in replicatedLog[n][latestCheckpoint.counter + i - 2] }
        executionCounter[n] = latestCheckpoint.counter
        lastVotePayload[n] = 1
        currentLease[n] = Lease.none
        canTakeCheckpoint[n] = false
        isTakingCheckpoint[n] = false
    }

    @TLAName("NetworkFailure") @Action mutating func networkFailure(@In(\Self.node) src: Member, @In(\Self.node) dst: Member) throws {
        try #when(src != dst)
        networkPath[Link(source: src, destination: dst)] = false
    }

    @Fair(.each) @TLAName("NetworkRecovery") @Action
    mutating func networkRecovery(@In(\Self.node) src: Member, @In(\Self.node) dst: Member) {
        networkPath[Link(source: src, destination: dst)] = true
    }

    @Fair(.strong, .each) @TLAName("StartCheckpoint") @Action mutating func start(@In(\Self.node) n: Member) throws {
        try #when(canTakeCheckpoint[n])
        isTakingCheckpoint[n] = true
    }

    @Fair(.strong, .each) @TLAName("ElectLeader") @Action mutating func electLeader(@In(\Self.node) n: Member) throws {
        try #when(leader == .noNode && isNodeUp[n] && !isTakingCheckpoint[n] && quorum[n])
        try #when(executionCounter[n] == firstOpen)
        leader = n
        canTakeCheckpoint[n] = false
    }

    @Fair(.strong, .each) @TLAName("SendReplicatedRequest") @Action mutating func send(@In(\Self.node) prospect: Member) throws {
        try #when(leader != .noNode && quorum[leader] && leader != prospect && connected[Link(source: leader, destination: prospect)])
        let replaceable = switch currentLease[leader] {
        case .none: true
        case .held(let holder, let counter):
            counter < timeoutCounter
                || (connected[Link(source: leader, destination: holder)] && counter < lastVotePayload[holder])
                || (incorrectlyReplaceLeaderLease && holder == leader)
        }
        try #when(replaceable)
        let index = firstOpen
        replicatedLog = TotalMap(keys: node) { n in
            oneWay[Link(source: leader, destination: n)] ? (1...maxLog).map { i in
                i == index ? prospect : (i <= replicatedLog[n].count ? replicatedLog[n][i - 1] : Member.noNode)
            } : replicatedLog[n]
        }
        currentLease[leader] = Lease.held(node: prospect, counter: index)
    }

    @Fair(.strong, .each) @TLAName("PropagateReplicatedRequest") @Action
    mutating func propagate(@In(\Self.node) src: Member, @In(\Self.node) dst: Member) throws {
        try #when(oneWay[Link(source: src, destination: dst)])
        replicatedLog[dst] = (1...maxLog).map { i in
            i <= replicatedLog[dst].count && replicatedLog[dst][i - 1] != .noNode
                ? replicatedLog[dst][i - 1] : (i <= replicatedLog[src].count ? replicatedLog[src][i - 1] : Member.noNode)
        }
    }

    @Fair(.strong, .each) @TLAName("ProcessReplicatedRequest") @Action mutating func process(@In(\Self.node) n: Member) throws {
        try #when(isNodeUp[n] && !isTakingCheckpoint[n])
        let i = executionCounter[n]
        try #when(i >= 1 && i <= replicatedLog[n].count && replicatedLog[n][i - 1] != .noNode)
        let request = replicatedLog[n][i - 1]
        canTakeCheckpoint[n] = leader != n && n == request && i >= timeoutCounter
        if n != leader {
            currentLease[n] = i < timeoutCounter ? Lease.none : Lease.held(node: request, counter: i)
        }
        executionCounter[n] = i + 1
    }

    @Fair(.strong, .each) @TLAName("FinishCheckpoint") @Action mutating func finish(@In(\Self.node) n: Member) throws {
        try #when(isTakingCheckpoint[n])
        lastVotePayload[n] = executionCounter[n]
        currentLease[n] = Lease.none
        canTakeCheckpoint[n] = false
        isTakingCheckpoint[n] = false
        latestCheckpoint = LogCheckpoint(log: replicatedLog[n].prefix(length: executionCounter[n] - 1), counter: executionCounter[n])
    }

    @TLAName("TriggerTimeout") @Action mutating func timeout() throws {
        try #when(node.contains { n in
            timeoutCounter >= 1 && timeoutCounter <= replicatedLog[n].count && replicatedLog[n][timeoutCounter - 1] != .noNode
        })
        canTakeCheckpoint = TotalMap(keys: node) { n in
            canTakeCheckpoint[n] && Self.leaseCounter(currentLease[n]) > timeoutCounter
        }
        isTakingCheckpoint = TotalMap(keys: node) { n in
            isTakingCheckpoint[n] && Self.leaseCounter(currentLease[n]) > timeoutCounter
        }
        timeoutCounter += 1
    }

    @Constraint var remainingLogSpace: Bool { !openIndices.isEmpty }
    @TLAName("NodeSymmetry") @Symmetry var nodeSymmetry: Set<Member> { node }

    @TLAName("TypeInvariant") @Invariant var typeInvariant: Bool {
        Set(isNodeUp.keys) == node && Set(networkPath.keys) == links && logValues.contains(leader)
            && Set(replicatedLog.keys) == node && node.allSatisfy { n in Array.all(of: logValues).contains(replicatedLog[n]) }
            && Set(executionCounter.keys) == node && Set(lastVotePayload.keys) == node
            && node.allSatisfy { n in indices.contains(executionCounter[n]) && indices.contains(lastVotePayload[n]) }
            && Set(currentLease.keys) == node && node.allSatisfy { n in
                switch currentLease[n] {
                case .none: true
                case .held(let holder, let counter): node.contains(holder) && indices.contains(counter)
                }
            }
            && Set(canTakeCheckpoint.keys) == node && Set(isTakingCheckpoint.keys) == node
            && indices.contains(timeoutCounter) && indices.contains(latestCheckpoint.counter)
            && Array.all(of: logValues).contains(latestCheckpoint.log)
    }

    @TLAName("SafetyInvariant") @Invariant var safetyInvariant: Bool {
        (leader == .noNode || (!canTakeCheckpoint[leader] && !isTakingCheckpoint[leader]
            && node.allSatisfy { n in
                (!canTakeCheckpoint[n] && !isTakingCheckpoint[n])
                    || Self.isHeld(currentLease[leader], by: n)
            }))
            && node.filter { n in canTakeCheckpoint[n] }.count <= 1
            && node.filter { n in isTakingCheckpoint[n] }.count <= 1
            && node.allSatisfy { n in
                (!isTakingCheckpoint[n] || canTakeCheckpoint[n])
                    && (!canTakeCheckpoint[n]
                        || (Self.isHeld(currentLease[n], by: n) && Self.leaseCounter(currentLease[n]) >= timeoutCounter))
            }
            && indices.allSatisfy { i in node.allSatisfy { a in node.allSatisfy { b in
                i > replicatedLog[a].count || i > replicatedLog[b].count || replicatedLog[a][i - 1] == .noNode
                    || replicatedLog[b][i - 1] == .noNode || replicatedLog[a][i - 1] == replicatedLog[b][i - 1]
            } } }
    }
}

package enum CheckpointCoordinationChecks {
    package typealias Run = CheckpointCoordinationModel.Machine.ValidationScenario

    package static var upstream: Run {
        get throws {
            .run("Upstream",
                     configuration: .init(node: [.n1, .n2, .n3], majority: 2, maxLog: 3, maxNat: 5, incorrectlyReplaceLeaderLease: false),
                     checking: [.TypeInvariant, .SafetyInvariant],
                     symmetry: .NodeSymmetry)
        }
    }

    package static var incorrectLease: Run {
        get throws {
            .run("IncorrectLease",
                     configuration: .init(node: [.n1, .n2, .n3], majority: 2, maxLog: 3, maxNat: 5, incorrectlyReplaceLeaderLease: true),
                     checking: [.TypeInvariant],
                     expectingViolations: [.SafetyInvariant],
                     symmetry: .NodeSymmetry)
        }
    }

    package static var scenarios: [Run] { get throws { try [upstream, incorrectLease] } }
}
