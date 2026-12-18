// Each resource manager runs one Paxos instance. All must prepare to commit; one abort suffices.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/transaction_commit/PaxosCommit.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct PaxosCommitModel {
    package enum Manager: CaseIterable { case r1, r2 }
    package enum Acceptor: CaseIterable { case a1, a2, a3 }
    package enum Outcome: String, CaseIterable {
        case prepared, aborted
        case noValue = "none"
    }
    package enum RMState: String, CaseIterable { case working, prepared, committed, aborted }
    package struct AcceptedState: Hashable {
        package var mbal: Int
        package var bal: Int
        package var val: Outcome
    }
    package struct Reply: Hashable {
        package let acc: Acceptor
        package let bal: Int
        package let val: Outcome
    }
    @TLATag("type")
    package enum Message: Hashable {
        @TLAName("phase1a") case prepare(ins: Manager, bal: Int)
        @TLAName("phase1b") case promise(ins: Manager, mbal: Int, bal: Int, val: Outcome, acc: Acceptor)
        @TLAName("phase2a") case proposal(ins: Manager, bal: Int, val: Outcome)
        @TLAName("phase2b") case vote(acc: Acceptor, ins: Manager, bal: Int, val: Outcome)
        @TLAName("Commit") case commit
        @TLAName("Abort") case abort
    }

    @TLADomain(Set<Set<Set<Acceptor>>>([
        Set<Set<Acceptor>>([[Acceptor.a1, Acceptor.a2], [Acceptor.a1, Acceptor.a3], [Acceptor.a2, Acceptor.a3]])
    ])) package let quorums: Set<Set<Acceptor>>

    @Assumption var quorumsUseAcceptors: Bool {
        quorums.allSatisfy { quorum in quorum.isSubset(of: Set(Acceptor.allCases)) }
    }

    @Assumption var quorumsIntersect: Bool {
        quorums.allSatisfy { quorum in quorums.allSatisfy { other in !quorum.intersection(other).isEmpty } }
    }

    static let ballots = 0...1
    static let laterBallots = 1...1

    private(set) package var rmState: [Manager: RMState] = [.r1: .working, .r2: .working]
    private(set) package var aState: [Manager: [Acceptor: AcceptedState]] = [
        .r1: [.a1: AcceptedState(mbal: 0, bal: -1, val: .noValue), .a2: AcceptedState(mbal: 0, bal: -1, val: .noValue),
              .a3: AcceptedState(mbal: 0, bal: -1, val: .noValue)],
        .r2: [.a1: AcceptedState(mbal: 0, bal: -1, val: .noValue), .a2: AcceptedState(mbal: 0, bal: -1, val: .noValue),
              .a3: AcceptedState(mbal: 0, bal: -1, val: .noValue)]
    ]
    private(set) package var msgs: Set<Message> = []

    @TLAName("RMPrepare") @Action mutating func prepare(manager: Manager) throws {
        try require(rmState[manager] == .working)
        rmState[manager] = .prepared
        msgs.insert(.proposal(ins: manager, bal: 0, val: .prepared))
    }

    @TLAName("RMChooseToAbort") @Action mutating func abort(manager: Manager) throws {
        try require(rmState[manager] == .working)
        rmState[manager] = .aborted
        msgs.insert(.proposal(ins: manager, bal: 0, val: .aborted))
    }

    @TLAName("RMRcvCommitMsg") @Action mutating func receiveCommit(manager: Manager) throws {
        try require(msgs.contains(.commit))
        rmState[manager] = .committed
    }

    @TLAName("RMRcvAbortMsg") @Action mutating func receiveAbort(manager: Manager) throws {
        try require(msgs.contains(.abort))
        rmState[manager] = .aborted
    }

    @TLAName("Phase1a") @Action mutating func requestPromise(@In(Self.laterBallots) ballot: Int, manager: Manager) {
        msgs.insert(.prepare(ins: manager, bal: ballot))
    }

    @TLAName("Phase1b") @Action mutating func promise(acceptor: Acceptor) throws {
        let manager = try oneOf(Manager.allCases)
        let ballot = try oneOf(Self.laterBallots)
        try require(msgs.contains(.prepare(ins: manager, bal: ballot)))
        try require(aState[manager]![acceptor]!.mbal < ballot)
        let last = aState[manager]![acceptor]!
        msgs.insert(.promise(ins: manager, mbal: ballot, bal: last.bal, val: last.val, acc: acceptor))
        aState[manager]![acceptor]!.mbal = ballot
    }

    @TLAName("Phase2a") @Action mutating func propose(@In(Self.laterBallots) ballot: Int, manager: Manager) throws {
        try require(!msgs.contains { m in
            if case .proposal(manager, ballot, _) = m { return true }
            return false
        })
        let quorum = try oneOf(quorums)
        let replies = Set(msgs.compactMap { m -> Reply? in
            guard case let .promise(ins, mbal, bal, val, acc) = m, ins == manager, mbal == ballot, quorum.contains(acc) else {
                return nil
            }
            return Reply(acc: acc, bal: bal, val: val)
        })
        try require(quorum.allSatisfy { acceptor in replies.contains { $0.acc == acceptor } })
        let value = replies.allSatisfy { $0.bal == -1 } ? Outcome.aborted
            : choose(from: replies) { r in replies.allSatisfy { $0.bal <= r.bal } }.val
        msgs.insert(.proposal(ins: manager, bal: ballot, val: value))
    }

    @TLAName("Phase2b") @Action mutating func vote(acceptor: Acceptor) throws {
        let manager = try oneOf(Manager.allCases)
        let ballot = try oneOf(Self.ballots)
        let value = try oneOf([Outcome.prepared, .aborted])
        try require(msgs.contains(.proposal(ins: manager, bal: ballot, val: value)))
        try require(aState[manager]![acceptor]!.mbal <= ballot)
        aState[manager]![acceptor] = AcceptedState(mbal: ballot, bal: ballot, val: value)
        msgs.insert(.vote(acc: acceptor, ins: manager, bal: ballot, val: value))
    }

    @TLAName("Decide") @Action mutating func decide() throws {
        let prepared = Manager.allCases.allSatisfy { manager in
            Self.ballots.contains { ballot in quorums.contains { quorum in quorum.allSatisfy { acceptor in
                msgs.contains(.vote(acc: acceptor, ins: manager, bal: ballot, val: .prepared)) } } }
        }
        let aborted = Manager.allCases.contains { manager in
            Self.ballots.contains { ballot in quorums.contains { quorum in quorum.allSatisfy { acceptor in
                msgs.contains(.vote(acc: acceptor, ins: manager, bal: ballot, val: .aborted)) } } }
        }
        if try oneOf([true, false]) {
            try require(prepared)
            msgs.insert(.commit)
        } else {
            try require(aborted)
            msgs.insert(.abort)
        }
    }

    /// Upstream `PCTypeOK`: every resource manager and acceptor state, and every message, lies in its range.
    @TLAName("PCTypeOK") @Invariant var wellTyped: Bool {
        Set(rmState.keys) == Set(Manager.allCases)
            && Set(aState.keys) == Set(Manager.allCases)
            && aState.values.allSatisfy { states in
                Set(states.keys) == Set(Acceptor.allCases)
                    && states.values.allSatisfy { Self.ballots.contains($0.mbal) && (-1...1).contains($0.bal) }
            }
            && msgs.allSatisfy { m in
                switch m {
                case .prepare(_, let bal): bal == 1
                case .promise(_, let mbal, let bal, _, _): mbal >= 0 && mbal <= 1 && bal >= -1 && bal <= 1
                case .proposal(_, let bal, let val): bal >= 0 && bal <= 1 && val != .noValue
                case .vote(_, _, let bal, let val): bal >= 0 && bal <= 1 && val != .noValue
                case .commit: true
                case .abort: true
                }
            }
    }
}

package enum PaxosCommitChecks {
    package typealias Run = PaxosCommitModel.Machine.ValidationScenario

    package static var published: Run {
        get throws {
            try .run("published",
                     configuration: .init(quorums: [[.a1, .a2], [.a1, .a3], [.a2, .a3]]),
                     checking: [.PCTypeOK])
        }
    }
}
