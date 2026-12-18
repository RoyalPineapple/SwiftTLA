import SwiftTLA
import SwiftTLAMacros

/// Messages of an enum with payloads read by case patterns in helpers: `Set(compactMap)` with `if case` and
/// `guard case`, `contains` with a pattern test, `filter` and a helper body with the `if case` expression, a
/// pattern that compares payload values with names in scope and an enum case, and a `switch` case naming two cases.
///
/// Hand count of its states: each manager has sent nothing, a promise, or a promise and a vote (`vote` needs the
/// manager's promise and no vote of its own): 3 * 3 = 9. `decide` adds a commit once both managers have voted: 1.
/// Total: 10 states. `decide` stays enabled after the commit, so no state deadlocks.
@TLAModel
struct VariantPatternProbe {
    enum Manager: CaseIterable, Sendable { case r1, r2 }
    enum Outcome: String, CaseIterable, Sendable { case prepared, aborted }
    @TLATag("type")
    enum Message: Hashable, Sendable {
        @TLAName("phase1b") case promise(ins: Manager, bal: Int, val: Outcome)
        @TLAName("phase2b") case vote(ins: Manager, bal: Int, val: Outcome)
        @TLAName("Commit") case commit
        @TLAName("Abort") case abort
    }
    struct Reply: Hashable, Sendable {
        let bal: Int
        let val: Outcome
    }
    private(set) var msgs: Set<Message> = Set<Message>([])
    static let managers = Set<Manager>([.r1, .r2])

    static func replies(_ msgs: Set<Message>, _ i: Manager) -> Set<Reply> {
        Set(msgs.compactMap { m -> Reply? in
            if case let .promise(ins, bal, val) = m, ins == i { return Reply(bal: bal, val: val) }
            return nil
        })
    }

    static func guardedReplies(_ msgs: Set<Message>, _ i: Manager) -> Set<Reply> {
        Set(msgs.compactMap { m -> Reply? in
            guard case .promise(i, let bal, let val) = m, bal >= 0 else { return nil }
            return Reply(bal: bal, val: val)
        })
    }

    static func expressionReplies(_ msgs: Set<Message>, _ i: Manager) -> Set<Reply> {
        Set(msgs.compactMap { m in if case .promise(i, let bal, let val) = m { Reply(bal: bal, val: val) } else { nil } })
    }

    static func voted(_ msgs: Set<Message>, _ i: Manager, _ b: Int) -> Bool {
        msgs.contains { m in
            if case .vote(let ins, b, .prepared) = m, ins == i { return true }
            return false
        }
    }

    static func anyVote(_ msgs: Set<Message>, _ i: Manager) -> Bool {
        msgs.contains(where: { m in
            guard case .vote(i, _, _) = m else { return false }
            return true
        })
    }

    static func isCommit(_ m: Message) -> Bool {
        if case .commit = m { true } else { false }
    }

    static func votes(_ msgs: Set<Message>, _ i: Manager) -> Set<Message> {
        msgs.filter { m in if case .vote(i, _, _) = m { true } else { false } }
    }

    static func isDecision(_ m: Message) -> Bool {
        switch m {
        case .commit, .abort: true
        case .promise, .vote: false
        }
    }

    @Action("promise") mutating func promise(manager: Manager) throws {
        try require(Self.replies(msgs, manager).isEmpty)
        msgs.insert(Message.promise(ins: manager, bal: 0, val: Outcome.prepared))
    }

    @Action("vote") mutating func vote(manager: Manager) throws {
        try require(!Self.guardedReplies(msgs, manager).isEmpty && !Self.voted(msgs, manager, 0))
        msgs.insert(Message.vote(ins: manager, bal: 0, val: Outcome.prepared))
    }

    @Action("decide") mutating func decide() throws {
        try require(Self.managers.allSatisfy { manager in Self.anyVote(msgs, manager) })
        try require(!Self.votes(msgs, Manager.r1).isEmpty)
        msgs.insert(Message.commit)
    }

    @Invariant("VotesFollowPromises") var votesFollowPromises: Bool {
        Self.managers.allSatisfy { manager in !Self.anyVote(msgs, manager) || !Self.replies(msgs, manager).isEmpty }
    }

    @Invariant("DecisionIsCommit") var decisionIsCommit: Bool {
        msgs.allSatisfy { m in !Self.isDecision(m) || Self.isCommit(m) }
    }

    @Invariant("RepliesAgree") var repliesAgree: Bool {
        Self.managers.allSatisfy { manager in Self.replies(msgs, manager) == Self.expressionReplies(msgs, manager) }
    }
}
