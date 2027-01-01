package struct TransitionEffectCall {
    package static let root = "$swiftTLA.effects"
    package static let empty = StateExpr.tupleLiteral([])
    package let value: StateExpr

    package init(_ name: String, fields: [StateRecordExpression.Field]) {
        let payload = fields.isEmpty ? StateExpr.tupleLiteral([]) : .recordLiteral(.init(orderedFields: fields))
        value = .recordLiteral(.init([name: payload]))
    }

    package var append: AlgorithmStatementModel {
        .set(target: .root(Self.root), value: .tupleAppend(.variable(Self.root), value))
    }
}
