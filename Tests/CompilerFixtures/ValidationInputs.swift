import SwiftTLA

/// Selects a declared invariant as the model's initial-state predicate.
/// Variable domains must enumerate every value the predicate permits.
package func InitialStates(satisfying invariant: InvDecl) -> InitialStatesDecl {
  .init(invariant: invariant.reference)
}

/// Requires weak fairness only for nonstuttering steps that preserve this value.
package func WeakFairnessNext(preserving value: some TypedExpression) -> FairnessDecl {
  FairnessDecl(.weakFairnessNextPreserving(value.stateExpr))
}
/// Counts steps that change the projection and leave the preserved value unchanged.
package func WeakFairnessNext(on projection: some TypedExpression, preserving value: some TypedExpression) -> FairnessDecl {
  FairnessDecl(.projected(.weakFairnessNextPreserving(value.stateExpr), projection.stateExpr))
}
package func WeakFairnessNext(on projection: some TypedExpression) -> FairnessDecl {
  FairnessDecl(.projected(.weakFairnessNext, projection.stateExpr))
}
package func StrongFairnessNext(on projection: some TypedExpression) -> FairnessDecl {
  FairnessDecl(.projected(.strongFairnessNext, projection.stateExpr))
}
package func WeakFairnessNext() -> FairnessDecl {
  FairnessDecl(.weakFairnessNext)
}
package func StrongFairnessNext() -> FairnessDecl {
  FairnessDecl(.strongFairnessNext)
}

package func ActionConstraint<Value: TLAValueType>(
  on value: some TypedExpression<Value>,
  _ predicate: (Expr<Value>, Expr<Value>) -> some TypedExpression<Bool>
) -> ActionConstraintDecl {
  ActionConstraintDecl(predicate(value.expr, Expr(.nextState(value.stateExpr))).stateExpr)
}

package func FairnessProfile<Label: CaseIterable & RawRepresentable & Sendable>(
    _name: String = "", excluding labels: [Label]
) -> FairnessProfileDecl where Label.RawValue == String {
    .init(name: _name, excludedLabels: labels.map { .init(name: $0.rawValue) })
}

// Inside `#spec`, a literal name registers the profile without a binding.
package func FairnessProfile<Label: CaseIterable & RawRepresentable & Sendable>(
    _ name: String, excluding labels: [Label]
) -> FairnessProfileDecl where Label.RawValue == String {
    .init(name: name, excludedLabels: labels.map { .init(name: $0.rawValue) })
}

package func Bind<Value: TLAValueType>(
    _ parameter: ModelParameter<Value>, to value: some TypedExpression<Value>
) -> ValidationBinding {
    .init(parameter: parameter.reference, value: value.stateExpr)
}

package func Bind<Element: TLAValueType>(
    _ parameter: ModelParameter<Set<Element>>, to value: Set<Element>
) -> ValidationBinding {
    .init(parameter: parameter.reference, value: value.stateExpr)
}

@resultBuilder
package enum ValidationBuilder {
    public static func buildBlock(_ bindings: ValidationBinding...) -> [ValidationBinding] { bindings }
}

/// Declares a validation scenario with an explicit identity in a specification builder.
package func Validation(_ name: String, label: String? = nil,
                       @ValidationBuilder _ bindings: () -> [ValidationBinding]) -> ValidationDeclaration {
    .init(name: name, displayLabel: label, bindings: bindings())
}

/// Used by `#spec` after it supplies the enclosing immutable binding name.
package func Validation(_name name: String, label: String? = nil,
                       @ValidationBuilder _ bindings: () -> [ValidationBinding]) -> ValidationDeclaration {
    .init(name: name, displayLabel: label, bindings: bindings())
}

package func Validation(label: String? = nil,
                       @ValidationBuilder _ bindings: () -> [ValidationBinding]) -> ValidationDeclaration {
    preconditionFailure("An unnamed Validation must be bound to let inside #spec.")
}
