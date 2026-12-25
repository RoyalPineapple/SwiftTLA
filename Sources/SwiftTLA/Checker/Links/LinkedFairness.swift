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
    /// Whether the step falls under the condition.
    let covers: (Step) -> Bool
    /// For `@Fair(.each)`: the step with its arguments, as Swift prints it. Each is a condition of its own.
    let each: ((Step) -> String)?

    public init(_ name: String, strong: Bool, covers: @escaping (Step) -> Bool, each: ((Step) -> String)? = nil) {
        self.name = name
        self.strong = strong
        self.covers = covers
        self.each = each
    }
}

extension _LinkedComposable {
    /// A model whose fairness marks the macro does not write yet. The composer then judges none of its temporal
    /// claims, so a temporal claim it can't read the promises of stays undecided instead of breaking unfairly.
    @_documentation(visibility: internal)
    public static var _linkedFairness: [_LinkedFairness<Self>]? { nil }
}

/// One fairness condition of one member, as the composer names it: each member's conditions are its own, and an
/// `@Fair(.each)` condition is one per value of its arguments.
package struct LinkedFairnessCondition: Hashable {
    let member: Int
    /// The condition's position in its member's list.
    let index: Int
    let each: String?
    /// Its name in the report.
    package let name: String
    package let strong: Bool

    package static func == (lhs: Self, rhs: Self) -> Bool {
        (lhs.member, lhs.index, lhs.each) == (rhs.member, rhs.index, rhs.each)
    }

    package func hash(into hasher: inout Hasher) {
        hasher.combine(member)
        hasher.combine(index)
        hasher.combine(each)
    }
}

extension _LinkedFairness {
    /// The conditions of member `member` that `step` falls under.
    static func conditions(_ list: [Self], of step: Step, member: Int) -> [LinkedFairnessCondition] {
        list.enumerated().compactMap { index, condition in
            guard condition.covers(step) else { return nil }
            let each = condition.each?(step)
            return LinkedFairnessCondition(member: member, index: index, each: each,
                                           name: each ?? condition.name, strong: condition.strong)
        }
    }
}
