/// One fairness condition the author marks on a model, as the composer reads it from the author's struct: its name in
/// the report, whether it is strong, and the steps it covers. The macro writes the model's list
/// (`_LinkedComposable._linkedFairness`) from the gate's resolved model, the same marks the TLA+ export writes.
@_documentation(visibility: internal)
public struct _LinkedFairness<Model: _LinkedModel> {
    /// A step of the model: one of its turns, or an input it takes.
    public enum Step {
        case turn(Model._Turn)
        case input(Model._Input)
    }

    /// The condition's name in the report: `Next`, `ring`.
    public let name: String
    public let strong: Bool
    /// Whether the step falls under the condition. Nil for the whole next step (`@Fair` on the model, `.next`), which
    /// covers every step of the composition the model is the top of, its members' and their deliveries too.
    let covers: ((Step) -> Bool)?
    /// For `@Fair(.each)`: the step with its arguments, as Swift prints it. Each is a condition of its own.
    let each: ((Step) -> String)?

    public init(_ name: String, strong: Bool, covers: @escaping (Step) -> Bool, each: ((Step) -> String)? = nil) {
        self.init(name: name, strong: strong, covers: covers, each: each)
    }

    private init(name: String, strong: Bool, covers: ((Step) -> Bool)?, each: ((Step) -> String)?) {
        self.name = name
        self.strong = strong
        self.covers = covers
        self.each = each
    }

    /// The whole next step: `@Fair` on the model.
    public static func next(strong: Bool) -> Self { Self(name: "Next", strong: strong, covers: nil, each: nil) }
}

extension _LinkedComposable {
    /// A model whose fairness marks the macro does not write yet. The composer then judges none of its temporal
    /// claims, so a temporal claim it can't read the promises of stays undecided instead of breaking unfairly.
    @_documentation(visibility: internal)
    public static var _linkedFairness: [_LinkedFairness<Self>]? { nil }

    /// A model whose turns are not one fixed list.
    @_documentation(visibility: internal)
    public static var _fixedTurns: [_Turn]? { nil }
}

/// One fairness condition of a composition, as the composer names it: each member's conditions are its own, an
/// `@Fair(.each)` condition is one per value of its arguments, and each mailbox is one of its own.
package struct LinkedFairnessCondition: Hashable {
    /// The member whose mark it is, or the mailbox it takes from (`delivery`).
    private let owner: Owner
    /// The condition's position in its member's list.
    private let index: Int
    private let each: String?
    /// Its name in the report.
    package let name: String
    package let strong: Bool

    private enum Owner: Hashable {
        case member(Int)
        case box(Int)
    }

    init(member: Int, index: Int, each: String?, name: String, strong: Bool) {
        self.init(owner: .member(member), index: index, each: each, name: name, strong: strong)
    }

    private init(owner: Owner, index: Int, each: String?, name: String, strong: Bool) {
        (self.owner, self.index, self.each, self.name, self.strong) = (owner, index, each, name, strong)
    }

    /// Taking the front of mailbox `box`, whatever it holds: weakly fair, as the export promises each mailbox's
    /// delivery (`m_receive`, `memberSaid`), whatever the receiver marks on the action it takes.
    static func delivery(box: Int, name: String) -> Self {
        Self(owner: .box(box), index: 0, each: nil, name: name, strong: false)
    }

    /// Orders conditions of the same name: a member's before a mailbox's, then by number and position.
    var rank: [Int] {
        switch owner {
        case .member(let member): [0, member, index]
        case .box(let box): [1, box, index]
        }
    }

    package static func == (lhs: Self, rhs: Self) -> Bool {
        (lhs.owner, lhs.index, lhs.each) == (rhs.owner, rhs.index, rhs.each)
    }

    package func hash(into hasher: inout Hasher) {
        hasher.combine(owner)
        hasher.combine(index)
        hasher.combine(each)
    }
}

extension _LinkedFairness {
    /// The conditions of member `member` that `step` falls under, the whole next step aside.
    static func conditions(_ list: [Self], of step: Step, member: Int) -> [LinkedFairnessCondition] {
        list.enumerated().compactMap { index, condition in
            guard condition.covers?(step) == true else { return nil }
            let each = condition.each?(step)
            return LinkedFairnessCondition(member: member, index: index, each: each,
                                           name: each ?? condition.name, strong: condition.strong)
        }
    }

    /// The whole next step of member `member`, if it marks one.
    static func whole(_ list: [Self], member: Int) -> [LinkedFairnessCondition] {
        list.enumerated().compactMap { index, condition in
            condition.covers == nil
                ? LinkedFairnessCondition(member: member, index: index, each: nil, name: condition.name, strong: condition.strong)
                : nil
        }
    }
}

extension _LinkedFairness {
    /// The model's conditions, or nil when some part's marks are not written: the macro joins a holder's own marks
    /// with each owned member's (`_ownedMemberFairness`).
    @_documentation(visibility: internal)
    public static func all(_ parts: [[Self]?]) -> [Self]? {
        var all: [Self] = []
        for part in parts {
            guard let part else { return nil }
            all += part
        }
        return all
    }
}

/// The conditions an `@Owned` member's turns fall under, in box `box` of its holder's turns, as the member marks its
/// processes. Inside its holder a member's own `@Fair` and its actions' marks promise nothing, as in the TLA+ export:
/// its actions run only inside its holder's steps. Nil: the member's marks are not written.
@_documentation(visibility: internal)
public func _ownedMemberFairness<Holder: _LinkedComposable, Member: _LinkedComposable>(
    _ member: KeyPath<Holder, Member>, box: Int, named role: String
) -> [_LinkedFairness<Holder>]? where Holder._Turn == _OwnedTurn, Member._Turn == Int {
    _LinkedFairness<Holder>.owned(Member.self, box: box, named: role, copies: false) { turn in
        turn.inner.isEmpty ? turn.turn : nil
    }
}

/// The conditions of an `@Owned` member that holds members of its own. Its holder wraps each of the member's turns
/// (`_visitOwnedTurns`): a member whose turns change from state to state is wrapped whole, any other by its number in
/// the member's fixed list of turns.
@_documentation(visibility: internal)
public func _ownedMemberFairness<Holder: _LinkedComposable, Member: _LinkedComposable>(
    _ member: KeyPath<Holder, Member>, box: Int, named role: String
) -> [_LinkedFairness<Holder>]? where Holder._Turn == _OwnedTurn, Member._Turn == _OwnedTurn {
    _LinkedFairness<Holder>.owned(Member.self, box: box, named: role, copies: false) { turn in
        if let inner = turn.inner.first { return inner }
        guard let fixed = Member._fixedTurns, fixed.indices.contains(turn.turn - 1) else { return nil }
        return fixed[turn.turn - 1]
    }
}

/// The conditions of a dictionary of `@Owned` copies of a model without members: as the TLA+ export writes them,
/// each copy's process is a condition of its own, apart from every other copy's.
@_documentation(visibility: internal)
public func _ownedMemberFairness<Holder: _LinkedComposable, Member: _LinkedComposable>(
    _ copies: KeyPath<Holder, [MemberID<Member>: Member]>, box: Int, named role: String
) -> [_LinkedFairness<Holder>]? where Holder._Turn == _OwnedTurn, Member._Turn == Int {
    _LinkedFairness<Holder>.owned(Member.self, box: box, named: role, copies: true) { turn in
        turn.inner.isEmpty ? turn.turn : nil
    }
}

/// A member whose marks are not read yet (a dictionary of copies that hold members of their own): its holder's
/// temporal claims stay undecided.
@_documentation(visibility: internal)
public func _ownedMemberFairness<Holder, Member>(_ member: KeyPath<Holder, Member>, box: Int, named role: String)
    -> [_LinkedFairness<Holder>]? where Holder: _LinkedComposable { nil }

extension _LinkedFairness {
    /// The member's conditions that cover some of its turns, as its holder's: a turn of the holder in box `box` falls
    /// under the condition that covers the member's turn it wraps (`wrapped`). For copies (`copies`), each copy keeps
    /// apart.
    static func owned<Member: _LinkedComposable>(
        _: Member.Type, box: Int, named role: String, copies: Bool, wrapped: @escaping (_OwnedTurn) -> Member._Turn?
    ) -> [Self]? where Model._Turn == _OwnedTurn {
        lift(Member.self, named: role, copies: copies) { step in
            guard case .turn(let turn) = step, turn.box == box, (turn.copy != nil) == copies,
                  let inner = wrapped(turn) else { return nil }
            return (turn.copy, inner)
        }
    }

    /// A mixed holder tags each owned member's turn with its role instead of numbering it in a box.
    @_documentation(visibility: internal)
    public static func mixed<Member: _LinkedComposable>(
        _: Member.Type, named role: String, unwrap: @escaping (Model._Turn) -> _MemberTurn?
    ) -> [Self]? {
        lift(Member.self, named: role, copies: false) { step in
            guard case .turn(let turn) = step, let inner = unwrap(turn)?.turn as? Member._Turn else { return nil }
            return (nil, inner)
        }
    }

    /// A member the composer cannot read makes the holder's fairness unavailable.
    @_documentation(visibility: internal)
    public static func mixed<Member>(_: Member.Type, named _: String, unwrap _: (Model._Turn) -> _MemberTurn?) -> [Self]? { nil }

    private static func lift<Member: _LinkedComposable>(
        _: Member.Type, named role: String, copies: Bool, memberTurn: @escaping (Step) -> (copy: Int?, turn: Member._Turn)?
    ) -> [Self]? {
        Member._linkedFairness.map { list in
            list.compactMap { condition in
                // The member's whole next step promises nothing inside its holder.
                guard let covers = condition.covers else { return nil }
                let each = condition.each
                return Self(role + "." + condition.name, strong: condition.strong, covers: { step in
                    memberTurn(step).map { covers(.turn($0.turn)) } ?? false
                }, each: copies || each != nil ? { step in
                    guard let (copy, turn) = memberTurn(step) else { return "" }
                    return [copy.map(String.init), each?(.turn(turn))].compactMap { $0 }.joined(separator: ",")
                } : nil)
            }
        }
    }
}
