import SwiftTLA

package struct CheckingRegister<Value: TLAValueType>: TypedExpression, Sendable {
    package let reference: CheckingRegisterReference

    package var expr: Expr<Value> { Expr(.checkingRegister(reference)) }
    package var stateExpr: StateExpr { expr.stateExpr }

    package func set(_ value: some TypedExpression<Value>) -> Expr<Bool> {
        Expr(.setCheckingRegister(reference, value.stateExpr))
    }
}

extension SpecificationScope {
    package func checkingRegister<Value: TLAValueType>(
        as: Value.Type, initial: some TypedExpression<Value>, _name: String = "",
        _sourceOffset: Int? = nil, _sourceLength: Int = 0
    ) -> CheckingRegister<Value> {
        let reference = CheckingRegisterReference(name: _name,
            sourceOffset: _sourceOffset, sourceLength: _sourceLength)
        checkingRegisters.append(.init(reference: reference,
            swiftType: swiftSurfaceTypeName(for: Value.self), initial: initial.stateExpr))
        return CheckingRegister(reference: reference)
    }
}
