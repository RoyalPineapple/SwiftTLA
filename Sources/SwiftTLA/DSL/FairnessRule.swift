/// A generated model action supplies its own typed selectors for fairness declarations.
public protocol FairnessAction: Sendable {
    associatedtype FairnessTarget: Sendable
}

/// A fairness requirement read from a model's source, like an `@Action` body.
///
/// A bare action name covers all its invocations. In a parameterized declaration,
/// `.strong(anyOf: [.takeLeft(seat: seat), .takeRight(seat: seat)])` creates one
/// obligation per seat. Other action arguments remain existential choices.
public enum FairnessRule<Action: FairnessAction>: Sendable {
    private static var declaration: Self {
        preconditionFailure("A @Fairness declaration is read by the SwiftTLA compiler.")
    }

    /// Weak fairness for a family of actions or the entire `.next` relation.
    public static func weak(_ action: Action.FairnessTarget) -> Self { declaration }
    public static func strong(_ action: Action.FairnessTarget) -> Self { declaration }

    /// Only steps that change the projection count as progress.
    public static func weak<Value>(_ action: Action.FairnessTarget, on projection: Value) -> Self { declaration }
    public static func strong<Value>(_ action: Action.FairnessTarget, on projection: Value) -> Self { declaration }

    /// A step of `.next` must also preserve the supplied value to count.
    public static func weak<Preserved>(_ action: Action.FairnessTarget, preserving value: Preserved) -> Self { declaration }
    public static func weak<Value, Preserved>(
        _ action: Action.FairnessTarget, on projection: Value, preserving value: Preserved
    ) -> Self { declaration }

    /// Names a selectable profile by its property name. The listed action families
    /// are removed from per-process groups only when a run selects this profile.
    public static func excluding(_ actions: [Action.FairnessTarget]) -> Self { declaration }

    /// One weak fairness obligation per process member, over its remaining turns.
    public static func weakForEachProcess(excluding turns: [Action.FairnessTarget]) -> Self { declaration }

    /// One strong fairness obligation per process member, over its remaining turns.
    public static func strongForEachProcess(excluding turns: [Action.FairnessTarget]) -> Self { declaration }

    /// One obligation over the disjunction of the listed actions.
    public static func weak(anyOf actions: [Action.FairnessTarget]) -> Self { declaration }
    public static func strong(anyOf actions: [Action.FairnessTarget]) -> Self { declaration }
}
