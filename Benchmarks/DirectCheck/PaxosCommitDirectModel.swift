import SwiftTLADirect

/// PaxosCommit with the method bodies of the upstream port (`transaction_commit/PaxosCommit.swift`) and `try`
/// before each `require` and `oneOf`. The quorums are an array, because `oneOf` takes an ordered collection.
struct PaxosCommitDirectModel: DirectModel {
    enum Manager: CaseIterable, Sendable { case r1, r2 }
    enum Acceptor: CaseIterable, Sendable { case a1, a2, a3 }
    enum Outcome: String, CaseIterable, Sendable {
        case prepared, aborted
        case noValue = "none"
    }
    enum RMState: String, CaseIterable, Sendable { case working, prepared, committed, aborted }
    struct AcceptedState: Hashable, Sendable {
        var mbal: Int
        var bal: Int
        var val: Outcome
    }
    struct Reply: Hashable, Sendable {
        let acc: Acceptor
        let bal: Int
        let val: Outcome
    }
    enum Message: Hashable, Sendable {
        case prepare(ins: Manager, bal: Int)
        case promise(ins: Manager, mbal: Int, bal: Int, val: Outcome, acc: Acceptor)
        case proposal(ins: Manager, bal: Int, val: Outcome)
        case vote(acc: Acceptor, ins: Manager, bal: Int, val: Outcome)
        case commit
        case abort
    }

    let quorums: [Set<Acceptor>]

    static let ballots = 0...1
    static let laterBallots = 1...1

    var rmState: [Manager: RMState] = [.r1: .working, .r2: .working]
    var aState: [Manager: [Acceptor: AcceptedState]] = [
        .r1: [.a1: AcceptedState(mbal: 0, bal: -1, val: .noValue), .a2: AcceptedState(mbal: 0, bal: -1, val: .noValue),
              .a3: AcceptedState(mbal: 0, bal: -1, val: .noValue)],
        .r2: [.a1: AcceptedState(mbal: 0, bal: -1, val: .noValue), .a2: AcceptedState(mbal: 0, bal: -1, val: .noValue),
              .a3: AcceptedState(mbal: 0, bal: -1, val: .noValue)]
    ]
    var msgs: Set<Message> = []

    mutating func prepare(manager: Manager) throws {
        try require(rmState[manager] == .working)
        rmState[manager] = .prepared
        msgs.insert(.proposal(ins: manager, bal: 0, val: .prepared))
    }

    mutating func abort(manager: Manager) throws {
        try require(rmState[manager] == .working)
        rmState[manager] = .aborted
        msgs.insert(.proposal(ins: manager, bal: 0, val: .aborted))
    }

    mutating func receiveCommit(manager: Manager) throws {
        try require(msgs.contains(.commit))
        rmState[manager] = .committed
    }

    mutating func receiveAbort(manager: Manager) throws {
        try require(msgs.contains(.abort))
        rmState[manager] = .aborted
    }

    mutating func requestPromise(ballot: Int, manager: Manager) throws {
        msgs.insert(.prepare(ins: manager, bal: ballot))
    }

    mutating func promise(acceptor: Acceptor) throws {
        let manager = try oneOf(Manager.allCases)
        let ballot = try oneOf(Self.laterBallots)
        try require(msgs.contains(.prepare(ins: manager, bal: ballot)))
        try require(aState[manager]![acceptor]!.mbal < ballot)
        let last = aState[manager]![acceptor]!
        msgs.insert(.promise(ins: manager, mbal: ballot, bal: last.bal, val: last.val, acc: acceptor))
        aState[manager]![acceptor]!.mbal = ballot
    }

    mutating func propose(ballot: Int, manager: Manager) throws {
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
            : replies.first { r in replies.allSatisfy { $0.bal <= r.bal } }!.val
        msgs.insert(.proposal(ins: manager, bal: ballot, val: value))
    }

    mutating func vote(acceptor: Acceptor) throws {
        let manager = try oneOf(Manager.allCases)
        let ballot = try oneOf(Self.ballots)
        let value = try oneOf([Outcome.prepared, .aborted])
        try require(msgs.contains(.proposal(ins: manager, bal: ballot, val: value)))
        try require(aState[manager]![acceptor]!.mbal <= ballot)
        aState[manager]![acceptor] = AcceptedState(mbal: ballot, bal: ballot, val: value)
        msgs.insert(.vote(acc: acceptor, ins: manager, bal: ballot, val: value))
    }

    mutating func decide() throws {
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

    var wellTyped: Bool {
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

    // The table of contents that the model macro will write. The action names are the upstream TLA+ names.
    static let actions = [
        DirectAction("RMPrepare", parameterCount: 1), DirectAction("RMChooseToAbort", parameterCount: 1),
        DirectAction("RMRcvCommitMsg", parameterCount: 1), DirectAction("RMRcvAbortMsg", parameterCount: 1),
        DirectAction("Phase1a", parameterCount: 2), DirectAction("Phase1b", parameterCount: 1),
        DirectAction("Phase2a", parameterCount: 2), DirectAction("Phase2b", parameterCount: 1), DirectAction("Decide")
    ]
    static let invariants = [DirectInvariant<Self>("PCTypeOK") { $0.wellTyped }]

    mutating func step(_ index: Int) throws -> String {
        switch index {
        case 0: try prepare(manager: oneOf(Manager.allCases))
        case 1: try abort(manager: oneOf(Manager.allCases))
        case 2: try receiveCommit(manager: oneOf(Manager.allCases))
        case 3: try receiveAbort(manager: oneOf(Manager.allCases))
        case 4: try requestPromise(ballot: oneOf(Self.laterBallots), manager: oneOf(Manager.allCases))
        case 5: try promise(acceptor: oneOf(Acceptor.allCases))
        case 6: try propose(ballot: oneOf(Self.laterBallots), manager: oneOf(Manager.allCases))
        case 7: try vote(acceptor: oneOf(Acceptor.allCases))
        default: try decide()
        }
        return Self.actions[index].name
    }
}
