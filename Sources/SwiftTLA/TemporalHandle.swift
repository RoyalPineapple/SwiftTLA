public func Temporal(label: String? = nil, _ condition: TemporalCondition<Expr<Bool>>) -> TemporalDecl {
    Temporal("", label: label, condition)
}

public func Temporal(
    _ name: String, label: String? = nil, _ condition: TemporalCondition<Expr<Bool>>
) -> TemporalDecl {
    .init(reference: .init(name: name, displayLabel: label), expr: condition.map(\.stateExpr))
}

/// Requires the complete temporal condition separately for every member of the domain.
public func Temporal<Domain: FormalSetValue>(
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
