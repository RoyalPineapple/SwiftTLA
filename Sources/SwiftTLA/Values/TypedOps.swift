// Int, Bool and Array are also formal expressions. Prefer Swift operators on
// concrete values so the solver need not explore a symbolic branch for each
// operand of a native predicate. An Expr operand or result still selects the DSL.

// Integer arithmetic preserves its value type across every expression source.
@_disfavoredOverload
public func +(_ lhs: some TypedExpression<Int>, _ rhs: some TypedExpression<Int>) -> Expr<Int> {
    Expr(.add(lhs.stateExpr, rhs.stateExpr))
}

@_disfavoredOverload
public func -(_ lhs: some TypedExpression<Int>, _ rhs: some TypedExpression<Int>) -> Expr<Int> {
    Expr(.subtract(lhs.stateExpr, rhs.stateExpr))
}

@_disfavoredOverload
public func *(_ lhs: some TypedExpression<Int>, _ rhs: some TypedExpression<Int>) -> Expr<Int> {
    Expr(.multiply(lhs.stateExpr, rhs.stateExpr))
}

@_disfavoredOverload
public func /(_ lhs: some TypedExpression<Int>, _ rhs: some TypedExpression<Int>) -> Expr<Int> {
    Expr(.swiftQuotient(lhs.stateExpr, rhs.stateExpr))
}

@_disfavoredOverload
public func %(_ lhs: some TypedExpression<Int>, _ rhs: some TypedExpression<Int>) -> Expr<Int> {
    Expr(.swiftRemainder(lhs.stateExpr, rhs.stateExpr))
}

@_disfavoredOverload
public prefix func -(_ value: some TypedExpression<Int>) -> Expr<Int> {
    Expr(.negate(value.stateExpr))
}

@_disfavoredOverload
public func <(_ lhs: some TypedExpression<Int>, _ rhs: some TypedExpression<Int>) -> Expr<Bool> {
    Expr(.lessThan(lhs.stateExpr, rhs.stateExpr))
}

@_disfavoredOverload
public func <=(_ lhs: some TypedExpression<Int>, _ rhs: some TypedExpression<Int>) -> Expr<Bool> {
    Expr(.lessOrEqual(lhs.stateExpr, rhs.stateExpr))
}

@_disfavoredOverload
public func >(_ lhs: some TypedExpression<Int>, _ rhs: some TypedExpression<Int>) -> Expr<Bool> {
    Expr(.greaterThan(lhs.stateExpr, rhs.stateExpr))
}

@_disfavoredOverload
public func >=(_ lhs: some TypedExpression<Int>, _ rhs: some TypedExpression<Int>) -> Expr<Bool> {
    Expr(.greaterOrEqual(lhs.stateExpr, rhs.stateExpr))
}

extension ClosedRange where Bound == Int {
    public func contains(_ value: some TypedExpression<Int>) -> Expr<Bool> {
        IntRange(lowerBound, through: upperBound).contains(value)
    }

    package func contains(_ field: SharedVariable<Int>) -> Expr<Bool> {
        Expr(boundsCheck(for: field.stateExpr))
    }

    package func contains(_ field: LocalVariable<Int>) -> Expr<Bool> {
        Expr(boundsCheck(for: field.stateExpr))
    }

    package func boundsCheck(for field: StateExpr) -> StateExpr {
        .and(.greaterOrEqual(field, .int(lowerBound)), .lessOrEqual(field, .int(upperBound)))
    }
}

public func ==<Left: TypedExpression, Right: TypedExpression>(
    _ lhs: Left, _ rhs: Right
) -> Expr<Bool> where Left.ExpressionValue == Right.ExpressionValue {
    Expr(.equal(lhs.stateExpr, rhs.stateExpr))
}

/// The same formal set may use different Swift storage at the two operands.
@_disfavoredOverload
public func ==<Left: FormalSetValue, Right: FormalSetValue>(
    _ lhs: some TypedExpression<Left>, _ rhs: some TypedExpression<Right>
) -> Expr<Bool> where Left.Element == Right.Element {
    Expr(.equal(lhs.stateExpr, rhs.stateExpr))
}

public func ==<Expression: TypedExpression>(_ lhs: Expression, _ rhs: Expression.ExpressionValue) -> Expr<Bool> {
    Expr(.equal(lhs.stateExpr, rhs.stateExpr))
}

public func ==<Expression: TypedExpression>(_ lhs: Expression.ExpressionValue, _ rhs: Expression) -> Expr<Bool> {
    Expr(.equal(lhs.stateExpr, rhs.stateExpr))
}

public func !=<Left: TypedExpression, Right: TypedExpression>(
    _ lhs: Left, _ rhs: Right
) -> Expr<Bool> where Left.ExpressionValue == Right.ExpressionValue {
    Expr(.notEqual(lhs.stateExpr, rhs.stateExpr))
}

@_disfavoredOverload
public func !=<Left: FormalSetValue, Right: FormalSetValue>(
    _ lhs: some TypedExpression<Left>, _ rhs: some TypedExpression<Right>
) -> Expr<Bool> where Left.Element == Right.Element {
    Expr(.notEqual(lhs.stateExpr, rhs.stateExpr))
}

public func !=<Expression: TypedExpression>(_ lhs: Expression, _ rhs: Expression.ExpressionValue) -> Expr<Bool> {
    Expr(.notEqual(lhs.stateExpr, rhs.stateExpr))
}

public func !=<Expression: TypedExpression>(_ lhs: Expression.ExpressionValue, _ rhs: Expression) -> Expr<Bool> {
    Expr(.notEqual(lhs.stateExpr, rhs.stateExpr))
}

public func ==<Element: NoneEncodedOptionalElement & TLAValueType>(_ lhs: some TypedExpression<Element?>, _ rhs: some TypedExpression<Element>) -> Expr<Bool> {
    Expr(.equal(lhs.stateExpr, .assertView(rhs.stateExpr, Element.presentValueShape)))
}

public func ==<Element: NoneEncodedOptionalElement & TLAValueType>(_ lhs: some TypedExpression<Element>, _ rhs: some TypedExpression<Element?>) -> Expr<Bool> {
    Expr(.equal(.assertView(lhs.stateExpr, Element.presentValueShape), rhs.stateExpr))
}

public func !=<Element: NoneEncodedOptionalElement & TLAValueType>(_ lhs: some TypedExpression<Element?>, _ rhs: some TypedExpression<Element>) -> Expr<Bool> {
    Expr(.notEqual(lhs.stateExpr, .assertView(rhs.stateExpr, Element.presentValueShape)))
}

public func !=<Element: NoneEncodedOptionalElement & TLAValueType>(_ lhs: some TypedExpression<Element>, _ rhs: some TypedExpression<Element?>) -> Expr<Bool> {
    Expr(.notEqual(.assertView(lhs.stateExpr, Element.presentValueShape), rhs.stateExpr))
}

@_disfavoredOverload
public func &&(_ lhs: some TypedExpression<Bool>, _ rhs: some TypedExpression<Bool>) -> Expr<Bool> {
    Expr(.and(lhs.stateExpr, rhs.stateExpr))
}

@_disfavoredOverload
public func ||(_ lhs: some TypedExpression<Bool>, _ rhs: some TypedExpression<Bool>) -> Expr<Bool> {
    Expr(.or(lhs.stateExpr, rhs.stateExpr))
}

@_disfavoredOverload
public prefix func !(_ value: some TypedExpression<Bool>) -> Expr<Bool> {
    Expr(.not(value.stateExpr))
}

// Integer-backed finite identities retain their domain when compared.
public func <<Value: FiniteTLAValueDomain & RawRepresentable>(
    _ lhs: some TypedExpression<Value>, _ rhs: some TypedExpression<Value>
) -> Expr<Bool> where Value.RawValue == Int {
    Expr(.lessThan(lhs.stateExpr, rhs.stateExpr))
}

public func <=<Value: FiniteTLAValueDomain & RawRepresentable>(
    _ lhs: some TypedExpression<Value>, _ rhs: some TypedExpression<Value>
) -> Expr<Bool> where Value.RawValue == Int {
    Expr(.lessOrEqual(lhs.stateExpr, rhs.stateExpr))
}

public func ><Value: FiniteTLAValueDomain & RawRepresentable>(
    _ lhs: some TypedExpression<Value>, _ rhs: some TypedExpression<Value>
) -> Expr<Bool> where Value.RawValue == Int {
    Expr(.greaterThan(lhs.stateExpr, rhs.stateExpr))
}

public func >=<Value: FiniteTLAValueDomain & RawRepresentable>(
    _ lhs: some TypedExpression<Value>, _ rhs: some TypedExpression<Value>
) -> Expr<Bool> where Value.RawValue == Int {
    Expr(.greaterOrEqual(lhs.stateExpr, rhs.stateExpr))
}
