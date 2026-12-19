import SwiftTLA
struct CompiledBindings: Sendable {
    private var values: [BinderID: CompiledValue]

    init() {
        values = [:]
    }

    func value(for binder: BinderID) throws -> CompiledValue {
        guard let value = values[binder] else {
            throw CompiledEvaluationError.unboundBinder(binder)
        }
        return value
    }

    func binding(_ value: CompiledValue, to binder: BinderID) -> CompiledBindings {
        var bound = self
        bound.values[binder] = value
        return bound
    }
}

package enum CompiledEvaluationError: Error, Sendable, CustomStringConvertible {
    case uninitializedVariable(VariableID)
    case invalidControlLocationID(ControlLocationID)
    case invalidRecordKey(CompiledValue)
    case unboundBinder(BinderID)
    case unresolvedOperator

    package var description: String {
        switch self {
        case .uninitializedVariable(let id): "Variable ID \(id.ordinal) has no initialized value"
        case .invalidControlLocationID(let id): "Control location ID \(id.ordinal) is outside the compiled layout"
        case .invalidRecordKey: "A compiled record key cannot be rendered as a field name"
        case .unboundBinder(let id): "Binder ID \(id.ordinal) has no value in this scope"
        case .unresolvedOperator: "The compiled operator is unavailable"
        }
    }
}
