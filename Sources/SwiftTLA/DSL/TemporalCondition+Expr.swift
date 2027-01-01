extension TemporalCondition where Expression == Expr<Bool> {
    public static func alwaysStep<Value: TLAValueType>(
        on value: some TypedExpression<Value>,
        _ predicate: (Expr<Value>, Expr<Value>) -> some TypedExpression<Bool>
    ) -> Self {
        let next = Expr<Value>(.nextState(value.stateExpr))
        return .always(Expr(.stutteringStep(value.stateExpr,
            predicate(value.expr, next).stateExpr)))
    }

    @_disfavoredOverload
    public static func always(_ predicate: some TypedExpression<Bool>) -> Self { .always(predicate.expr) }
    @_disfavoredOverload
    public static func eventually(_ predicate: some TypedExpression<Bool>) -> Self { .eventually(predicate.expr) }
    @_disfavoredOverload
    public static func alwaysEventually(_ predicate: some TypedExpression<Bool>) -> Self { .alwaysEventually(predicate.expr) }
    @_disfavoredOverload
    public static func eventuallyAlways(_ predicate: some TypedExpression<Bool>) -> Self { .eventuallyAlways(predicate.expr) }
    @_disfavoredOverload
    public static func leadsTo(_ source: some TypedExpression<Bool>, _ target: some TypedExpression<Bool>) -> Self {
        .leadsTo(source.expr, target.expr)
    }
    @_disfavoredOverload
    public static func conditional(_ predicate: some TypedExpression<Bool>, then yes: Self, else no: Self) -> Self {
        .conditional(predicate.expr, then: yes, else: no)
    }
}

extension TypedExpression where ExpressionValue == Bool {
    public func leadsTo(_ target: some TypedExpression<Bool>) -> TemporalCondition<Expr<Bool>> {
        .leadsTo(expr, target.expr)
    }
}
