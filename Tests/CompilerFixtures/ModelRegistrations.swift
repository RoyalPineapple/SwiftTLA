import SwiftTLA

/// Declares a module symbol that an `Instance` supplies with a `ModuleArgument`.
package func Parameter(
  _ name: String,
  kind: FormalModuleParameterKind = .constant
) -> FormalModuleParameter {
  FormalModuleParameter(name, kind: kind)
}

package func Refinement(
  _ name: String,
  instance: FormalModuleInstance,
  operator: RefinementDecl.Operator = .spec,
  mappings: [RefinementMapping],
  label: String? = nil
) -> RefinementDecl {
  Refinement(_name: name, instance: instance, operator: `operator`, mappings: mappings, label: label)
}

package func Refinement(
  _name: String = "",
  instance: FormalModuleInstance,
  operator: RefinementDecl.Operator = .spec,
  mappings: [RefinementMapping],
  label: String? = nil
) -> RefinementDecl {
  RefinementDecl(
    name: _name,
    instance: instance.reference,
    operator: `operator`,
    mappings: mappings,
    reference: .init(name: _name, displayLabel: label)
  )
}

package func Temporal(label: String? = nil, _ condition: TemporalCondition<Expr<Bool>>) -> TemporalDecl {
    Temporal("", label: label, condition)
}

package func Temporal(
    _ name: String, label: String? = nil, _ condition: TemporalCondition<Expr<Bool>>
) -> TemporalDecl {
    .init(reference: .init(name: name, displayLabel: label), expr: condition.map(\.stateExpr))
}

/// Requires the complete temporal condition separately for every member of the domain.
package func Temporal<Domain: FormalSetValue>(
    _ name: String = "", label: String? = nil, forEach domain: some TypedExpression<Domain>,
    file: StaticString = #fileID, line: UInt = #line, column: UInt = #column,
    _ condition: (Expr<Domain.Element>) -> TemporalCondition<Expr<Bool>>
) -> TemporalDecl {
    let binder = generatedBinderName(file: file, line: line, column: column)
    return .init(reference: .init(name: name, displayLabel: label),
        expr: condition(Expr(.variable(binder))).map(\.stateExpr),
        bindings: [.init(name: binder, domain: domain.stateExpr,
            generatedSwiftType: swiftSurfaceTypeName(for: Domain.Element.self))])
}
