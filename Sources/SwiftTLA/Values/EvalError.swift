package enum EvalError: Error, CustomStringConvertible, Equatable, Sendable {
    package enum ValueShape: String, Equatable, Sendable {
        case integer
        case boolean
        case set
        case sets
        case setOfSets = "set of sets"
        case sequence
        case function
        case functionAndSet = "function and set"
        case integerFunctionValues = "integer function values"
        case functionSetDomains = "function-set domains"
        case recordField = "record field"
    }

    package enum Callable: String, Equatable, Sendable {
        case foldFunction = "FoldFunction"
        case formalOperator = "formal operator"
        case recursiveOperator = "recursive operator"
    }

    package enum FormalArgumentKind: Equatable, Sendable {
        case value
        case `operator`(arity: Int)
    }

    case expected(ValueShape, actual: [CompiledValue])
    case noSatisfyingChoice
    case noMatchingCase
    case functionArgumentOutsideDomain(CompiledValue)
    case tupleIndexOutsideDomain(CompiledValue)
    case recordFieldUnavailable(CompiledValue)
    case invalidArity(Callable, expected: Int, actual: Int)
    case invalidFormalArgument(expected: FormalArgumentKind, actual: FormalArgumentKind)
    case recursiveArgumentOutsideDomain
    case invalidContinuation(availableValues: Int)
    case collectionState
    case powerSetTooLarge(actualCount: Int, maximumCount: Int)
    case nonEnumerableSequenceDomain
    case nonEnumerableIntegerDomain
    case nonEnumerableStringDomain
    case nonEnumerableKeyDomain
    case collectionCardinalityOverflow(NativeMachineEvaluationError.CollectionOperation, operands: [Int])
    case divisionByZero
    case negativeModuloDivisor(Int)
    case integerOverflow(NativeMachineEvaluationError.IntegerOperation, operands: [Int])
    case indexOutOfBounds(Int, Int)
    case emptySequence
    case recursionDepthExceeded(Int)
    case transitionPredicateRequiresGeneratedChecking
    case registersRequireGeneratedChecking
    case printTRequiresGeneratedEvaluation

    package var description: String {
        switch self {
        case .expected(let expected, let actual):
            return "Expected \(expected.rawValue); received \(actual.map(\.kindDescription).joined(separator: ", "))"
        case .noSatisfyingChoice: return "No value satisfies CHOOSE"
        case .noMatchingCase: return "No CASE branch matched"
        case .functionArgumentOutsideDomain(let argument):
            return "Function argument \(argument.kindDescription) is outside its domain"
        case .tupleIndexOutsideDomain(let argument):
            return "Tuple index \(argument.kindDescription) is outside its domain"
        case .recordFieldUnavailable(let argument):
            return "Record field \(argument.kindDescription) is unavailable"
        case .invalidArity(let callable, let expected, let actual):
            return "\(callable.rawValue) requires \(expected) arguments; received \(actual)"
        case .invalidFormalArgument(let expected, let actual):
            return "Formal argument kind differs: expected \(expected); received \(actual)"
        case .recursiveArgumentOutsideDomain:
            return "Recursive operator argument is outside its declared domain"
        case .invalidContinuation(let availableValues):
            return "Evaluator continuation has \(availableValues) values"
        case .collectionState: return "Collection evaluation reached an invalid state"
        case .nonEnumerableSequenceDomain: return NativeMachineEvaluationError.nonEnumerableSequenceDomain.description
        case .nonEnumerableIntegerDomain: return NativeMachineEvaluationError.nonEnumerableIntegerDomain.description
        case .nonEnumerableStringDomain: return NativeMachineEvaluationError.nonEnumerableStringDomain.description
        case .nonEnumerableKeyDomain: return NativeMachineEvaluationError.nonEnumerableKeyDomain.description
        case .powerSetTooLarge(let actualCount, let maximumCount):
            return "Power-set input has \(actualCount) members; the maximum is \(maximumCount)"
        case .collectionCardinalityOverflow(let operation, let operands):
            return "Collection \(operation.rawValue) cardinality exceeds Int for \(operands.map(String.init).joined(separator: ", "))"
        case .divisionByZero: return "Division by zero"
        case .negativeModuloDivisor(let divisor): return "Modulo requires a positive divisor; received \(divisor)"
        case .integerOverflow(let operation, let operands):
            return "Integer \(operation.rawValue) overflowed for \(operands.map(String.init).joined(separator: ", "))"
        case .indexOutOfBounds(let index, let count): return "Index \(index) out of bounds (1..\(count))"
        case .emptySequence: return NativeMachineEvaluationError.emptySequence.description
        case .recursionDepthExceeded(let limit): return "Evaluation exceeded recursive depth \(limit)"
        case .transitionPredicateRequiresGeneratedChecking:
            return "Transition predicates require generated native checking with both states"
        case .registersRequireGeneratedChecking:
            return "Checking registers require the generated native run context"
        case .printTRequiresGeneratedEvaluation:
            return "PrintT requires a generated native evaluation with an output recorder"
        }
    }
}

extension CompiledValue {
    package var kindDescription: String {
        switch self {
        case .integer: "integer"
        case .boolean: "boolean"
        case .string: "string"
        case .controlLocation: "control location"
        case .set: "set"
        case .tuple: "tuple"
        case .record: "record"
        case .function: "function"
        case .constant: "constant"
        }
    }
}

extension EvalError {
    package var nativeFailure: NativeMachineEvaluationError? {
        switch self {
        case .noSatisfyingChoice: .noSatisfyingChoice
        case .noMatchingCase: .noMatchingCase
        case .powerSetTooLarge(let count, let maximum):
            .powerSetTooLarge(actualCount: count, maximumCount: maximum)
        case .nonEnumerableSequenceDomain: .nonEnumerableSequenceDomain
        case .nonEnumerableIntegerDomain: .nonEnumerableIntegerDomain
        case .nonEnumerableStringDomain: .nonEnumerableStringDomain
        case .nonEnumerableKeyDomain: .nonEnumerableKeyDomain
        case .collectionCardinalityOverflow(let operation, let operands):
            .collectionCardinalityOverflow(operation, operands: operands)
        case .divisionByZero: .divisionByZero
        case .negativeModuloDivisor(let divisor): .negativeModuloDivisor(divisor)
        case .integerOverflow(let operation, let operands): .integerOverflow(operation, operands: operands)
        case .indexOutOfBounds(let index, let count): .indexOutOfBounds(index: index, count: count)
        case .emptySequence: .emptySequence
        case .recursionDepthExceeded(let limit): .recursionDepthExceeded(limit)
        case .tupleIndexOutsideDomain(.integer(let index)): .tupleIndexOutsideDomain(index)
        case .recordFieldUnavailable(.string(let field)): .recordFieldUnavailable(.init(formalString: field))
        case .functionArgumentOutsideDomain: .functionArgumentOutsideDomain
        case .recursiveArgumentOutsideDomain: .functionArgumentOutsideDomain
        default: nil
        }
    }
}
