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
