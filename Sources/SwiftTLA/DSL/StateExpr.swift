package enum CompilerControlSymbol: String, Sendable {
    case programCounter = "pc"
    case stack
    case procedure
    case done = "Done"
    case terminatingAction = "Terminating"
}

package func generatedBinderName(
    file: StaticString = #fileID,
    line: UInt = #line,
    column: UInt = #column
) -> String {
    let fileID = String(describing: file)
    let component = fileID.split(separator: "/").last ?? "binder"
    let stem = component.split(separator: ".").first ?? component
    let identifierStem = String(stem.map { character in
        character.isASCII && (character.isLetter || character.isNumber || character == "_")
            ? character
            : "_"
    })
    return "__binder_\(identifierStem)_\(line)_\(column)"
}

/// A local TLA+ operator declared inside a `LET … IN` expression.
///
/// The AST retains each operator's lexical scope for evaluation and rendering.
public struct LocalOperator: Hashable, Sendable {
    public let name: String
    public let parameters: [String]
    /// A bounded local recursive function parameter (`name[param \in domain]`).
    public let domain: StateExpr?
    public let body: StateExpr
    package let sourceIssue: SourceModelIssue?

    package let evaluatesArgumentsEagerly: Bool

    public init(_ name: String, parameters: [String] = [], domain: StateExpr? = nil, body: StateExpr) {
        self.init(name, parameters: parameters, domain: domain, body: body, evaluatesArgumentsEagerly: false)
    }

    package init(_ name: String, parameters: [String], domain: StateExpr? = nil, body: StateExpr, evaluatesArgumentsEagerly: Bool) {
        self.evaluatesArgumentsEagerly = evaluatesArgumentsEagerly
        self.name = name
        self.parameters = parameters
        self.domain = domain
        self.body = body
        if name.isEmpty {
            self.sourceIssue = .formalDeclaration(kind: "local operator", name: nil, problem: "it has no name")
        } else if domain != nil, parameters.count != 1 {
            self.sourceIssue = .formalDeclaration(kind: "bounded local function", name: name, problem: "it has \(parameters.count) parameters")
        } else {
            self.sourceIssue = nil
        }
    }
}

/// A formal function body with named, scoped inputs.
///
/// The evaluator binds its inputs while evaluating the formal operator that
/// receives it.
public struct FormalLambda: Hashable, Sendable {
    public let parameters: [String]
    public let body: StateExpr
    package let sourceIssue: SourceModelIssue?

    public init(parameters: [String], body: StateExpr) {
        self.parameters = parameters
        self.body = body
        if parameters.isEmpty {
            self.sourceIssue = .formalDeclaration(kind: "formal lambda", name: nil, problem: "it has no parameters")
        } else if Set(parameters).count != parameters.count {
            self.sourceIssue = .formalDeclaration(kind: "formal lambda", name: nil, problem: "it repeats a parameter name")
        } else {
            self.sourceIssue = nil
        }
    }
}

/// A formal operator passed or applied by the specification.
///
/// A lambda retains its parameters and body. A reference retains its operator
/// name and required arity. Compilation lowers both forms to private operator identities.
public indirect enum FormalOperator: Hashable, Sendable {
    case lambda(FormalLambda)
    case reference(String, arity: Int)

    public var arity: Int {
        switch self {
        case .lambda(let lambda): lambda.parameters.count
        case .reference(_, let arity): arity
        }
    }

}

/// One argument supplied to a formal operator call.
///
/// The cases preserve whether a TLA+ argument is a value or an operator.
public indirect enum FormalCallArgument: Hashable, Sendable {
    case value(StateExpr)
    case `operator`(FormalOperator)
}

/// One ordered parameter of a formal operator definition.
///
/// The order is part of TLA+ operator application.  Keeping the kind beside
/// the name lets the evaluator reject a value where the source requires an
/// operator, or the reverse, before it evaluates the definition body.
public enum FormalParameter: Hashable, Sendable {
    case value(String, typeName: String? = nil)
    case `operator`(String, arity: Int)

    public var name: String {
        switch self {
        case .value(let name, _), .operator(let name, _): name
        }
    }
}

/// An executable formal definition, including higher-order parameters.
///
/// This is distinct from a Swift function: its body stays in `StateExpr`, so
/// the evaluator, alpha-equivalence checker, and TLA+ exporter all observe
/// the same operation and its supplied operators.
public struct FormalOperatorDefinition: Hashable, Sendable {
    public let name: String
    public let parameters: [FormalParameter]
    public let body: StateExpr
    public let plusCalPhase: AuthoredPlusCalDeclarationPhase
    public let plusCalDependencies: [String]
    package let declaredResultType: CompiledValueType?
    package let evaluatesArgumentsEagerly: Bool
    package let sourceIssue: SourceModelIssue?

    public init(
        name: String,
        parameters: [FormalParameter],
        body: StateExpr,
        plusCalPhase: AuthoredPlusCalDeclarationPhase = .prelude,
        plusCalDependencies: [String] = []
    ) {
        self.init(name: name, parameters: parameters, body: body, plusCalPhase: plusCalPhase,
            plusCalDependencies: plusCalDependencies, evaluatesArgumentsEagerly: false)
    }

    package init(name: String, parameters: [FormalParameter], body: StateExpr,
                 plusCalPhase: AuthoredPlusCalDeclarationPhase = .prelude, plusCalDependencies: [String] = [],
                 declaredResultType: CompiledValueType? = nil,
                 evaluatesArgumentsEagerly: Bool) {
        self.declaredResultType = declaredResultType
        self.evaluatesArgumentsEagerly = evaluatesArgumentsEagerly
        self.name = name
        self.parameters = parameters
        self.body = body
        self.plusCalPhase = plusCalPhase
        self.plusCalDependencies = plusCalDependencies
        if name.isEmpty {
            self.sourceIssue = .formalDeclaration(kind: "formal operator", name: nil, problem: "it has no name")
        } else if Set(parameters.map(\.name)).count != parameters.count {
            self.sourceIssue = .formalDeclaration(kind: "formal operator", name: name, problem: "it repeats a parameter name")
        } else {
            self.sourceIssue = nil
        }
    }
}

public struct StateRecordExpression: Hashable, Sendable {
    public struct Field: Hashable, Sendable {
        public let name: String
        public let value: StateExpr

        public init(name: String, value: StateExpr) {
            self.name = name
            self.value = value
        }
    }

    public let fields: [Field]
    package let nativeType: CompiledValueType?

    public init(_ fields: [Field]) {
        self.fields = fields.sorted { $0.name < $1.name }
        nativeType = nil
    }

    public init(_ fields: [String: StateExpr]) {
        self.init(fields.map { .init(name: $0.key, value: $0.value) })
    }

    public init(orderedFields: [Field]) {
        fields = orderedFields
        nativeType = nil
    }

    package init(orderedFields: [Field], nativeType: CompiledValueType?) {
        fields = orderedFields
        self.nativeType = nativeType
    }

    package func mapValues(_ transform: (StateExpr) -> StateExpr) -> Self {
        .init(orderedFields: fields.map { .init(name: $0.name, value: transform($0.value)) }, nativeType: nativeType)
    }

    public func value(named name: String) -> StateExpr? {
        fields.first { $0.name == name }?.value
    }
}

/// An invalid construct retained in the typed source model until compilation.
public enum SourceModelIssue: Hashable, Sendable, CustomStringConvertible {
    public enum FiniteDomainProblem: String, Hashable, Sendable {
        case empty = "no finite values"
        case duplicate = "duplicate formal values"
    }
    case recordField(type: String)
    case functionLiteral(domain: String, duplicateValues: [String], missingValues: [String])
    case negativeSequenceLength(operation: String, lowerBound: Int)
    case finiteDomain(type: String, problem: FiniteDomainProblem)
    case finiteDomainValue(type: String, value: String)
    case actionBinding(action: String, parameter: String?, problem: String)
    case formalDeclaration(kind: String, name: String?, problem: String)
    case missingVariableInitializer(name: String, type: String)

    private var diagnostic: (code: CompilationDiagnostic.Code, expected: String, actual: String, nextSafeAction: String) {
        switch self {
        case .recordField(let type):
            return (
                .invalidTypedRecordField,
                "a field declared by \(type)",
                "an undeclared record field",
                "Use one of the fields declared by \(type), then compile again."
            )
        case .functionLiteral(let domain, let duplicates, let missing):
            let details = [
                duplicates.isEmpty ? nil : "repeated domain values: \(duplicates.joined(separator: ", "))",
                missing.isEmpty ? nil : "missing domain values: \(missing.joined(separator: ", "))"
            ].compactMap { $0 }.joined(separator: "; ")
            return (.invalidTypedFunctionLiteral, "one value for every member of \(domain)", details, "Provide every finite domain value exactly once, then compile again.")
        case .negativeSequenceLength(let operation, let lowerBound):
            return (.invalidSequenceLength, "a non-negative lower sequence length for \(operation)", "\(lowerBound)", "Use only non-negative sequence lengths, then compile again.")
        case .finiteDomain(let type, let problem):
            return (.invalidFiniteDomain, "a non-empty finite domain with distinct formal values for \(type)", problem.rawValue, "Declare one or more distinct finite values, then compile again.")
        case .finiteDomainValue(let type, let value):
            return (.invalidFiniteDomainValue, "a value declared by \(type).finiteValues", value, "Use a declared finite-domain value, then compile again.")
        case .actionBinding(let action, let parameter, let problem):
            let location = parameter.map { "parameter '\($0)' of action '\(action)'" } ?? "parameters of action '\(action)'"
            return (.invalidActionBinding, "a named parameter with a non-empty, distinct finite domain", "\(location): \(problem)", "Declare each action parameter once with one or more distinct values, then compile again.")
        case .formalDeclaration(let kind, let name, let problem):
            let location = name.map { "\(kind) '\($0)'" } ?? kind
            return (.invalidFormalDeclaration, "a valid \(kind) declaration", "\(location): \(problem)", "Correct the declaration, then compile again.")
        case .missingVariableInitializer(let name, let type):
            return (
                .missingVariableInitializer,
                "an explicit \(type) initial value for variable '\(name)'",
                "variable '\(name)' has no initial value",
                "Provide the initial value in Var or Variable, then compile again."
            )
        }
    }

    package func compilationDiagnostic(
        stage: CompilationDiagnostic.Stage,
        path: String
    ) -> CompilationDiagnostic {
        CompilationDiagnostic(
            code: diagnostic.code,
            stage: stage,
            path: path,
            expected: diagnostic.expected,
            actual: diagnostic.actual,
            nextSafeAction: diagnostic.nextSafeAction
        )
    }

    public var description: String { diagnostic.actual }
}

public struct _SelectionResultTypeHint: Hashable, Sendable {
    package let shape: FormalValueShape
    package init(_ shape: FormalValueShape) { self.shape = shape }
}

/// The exact source element type of an explicitly specialized empty set constructor.
public struct _EmptySetElementType: Hashable, Sendable {
    package let type: CompiledValueType
    package init(_ type: CompiledValueType) { self.type = type }
}

public indirect enum StateExpr: Hashable, Sendable {
    case sourceIssue(SourceModelIssue)
    case value(TLAValue)
    case integerSet
    case stringSet
    /// Every value of the model's type parameter with this name: TLA+'s `CONSTANT` set of keys.
    case typeParameterValues(String)
    case variable(String)
    case parameter(ParameterReference)
    case checkingRegister(CheckingRegisterReference)
    case setCheckingRegister(CheckingRegisterReference, StateExpr)
    case checkingLevel
    case checkingDiameter
    case processLocalFamily(String)
    case currentProcess
    case programCounter
    case procedureStack
    case controlLocation(ControlLocationReference)

    case add(StateExpr, StateExpr)
    case subtract(StateExpr, StateExpr)
    case multiply(StateExpr, StateExpr)
    case divide(StateExpr, StateExpr)
    case modulo(StateExpr, StateExpr)
    case swiftQuotient(StateExpr, StateExpr)
    case swiftRemainder(StateExpr, StateExpr)
    case negate(StateExpr)
    case assertView(StateExpr, FormalValueShape)
    case nextState(StateExpr)
    case stutteringStep(StateExpr, StateExpr)
    case integerDivide(StateExpr, StateExpr)

    case equal(StateExpr, StateExpr)
    case notEqual(StateExpr, StateExpr)
    case lessThan(StateExpr, StateExpr)
    case lessOrEqual(StateExpr, StateExpr)
    case greaterThan(StateExpr, StateExpr)
    case greaterOrEqual(StateExpr, StateExpr)

    case and(StateExpr, StateExpr)
    case or(StateExpr, StateExpr)
    case not(StateExpr)

    case ifThenElse(StateExpr, StateExpr, StateExpr)
    case printT(StateExpr)
    case printReturning(StateExpr, StateExpr)

    case setLiteral([StateExpr])
    case typedEmptySet(_EmptySetElementType)
    case `in`(StateExpr, StateExpr)
    case subset(StateExpr, StateExpr)
    case union(StateExpr, StateExpr)
    case intersection(StateExpr, StateExpr)
    case setDifference(StateExpr, StateExpr)
    case cardinality(StateExpr)
    case setFilter(StateExpr, String, StateExpr)
    case setMap(StateExpr, String, StateExpr)
    case powerSet(StateExpr)
    case sequenceSet(StateExpr)
    case unionAll(StateExpr)
    case integerRange(StateExpr, StateExpr)

    case tupleLiteral([StateExpr])
    case tupleAccess(StateExpr, Int)
    case tupleDynamicAccess(StateExpr, StateExpr)
    case tupleLength(StateExpr)
    case tupleAppend(StateExpr, StateExpr)
    case tupleHead(StateExpr)
    case tupleTail(StateExpr)
    case tupleConcatenate(StateExpr, StateExpr)
    case tupleRemoving(StateExpr, StateExpr)
    case tuplePrefix(StateExpr, StateExpr)
    /// The sequence with the element at a one-based index replaced. The index must be in range.
    case tupleReplacing(StateExpr, StateExpr, StateExpr)
    /// The sequence with the elements at two one-based indices exchanged. Both indices must be in range.
    case tupleSwapping(StateExpr, StateExpr, StateExpr)
    case sequenceSelect(StateExpr, String, StateExpr)

    case recordLiteral(StateRecordExpression)
    case recordAccess(StateExpr, String)
    case domain(StateExpr)
    case functionLiteral(StateExpr, String, StateExpr)
    case functionApply(StateExpr, StateExpr)
    case except(StateExpr, StateExpr, StateExpr)
    case caseExpr([StateExpr], StateExpr?)

    case forAll(StateExpr, String, StateExpr)
    case exists(StateExpr, String, StateExpr)
    case choose(StateExpr, String, StateExpr, preferredType: _SelectionResultTypeHint? = nil)
    case enabledAction(String, argument: StateExpr? = nil)

    case sequenceFromSet(StateExpr)
    case sequenceFromFunction(StateExpr)
    case setSum(StateExpr, StateExpr)
    case functionSet(StateExpr, StateExpr)
    case randomSubset(StateExpr, StateExpr)
    case randomElement(StateExpr)
    case foldFunction(FormalLambda, initial: StateExpr, sequence: StateExpr, direction: SequenceFoldDirection = .right)

    case operatorApplication(FormalOperator, [FormalCallArgument])

    case recursiveCall(String, [StateExpr])
    /// A scoped TLA+ `LET name == value IN body` value expression.
    case letValue(String, StateExpr, StateExpr)
    /// A Swift local whose initializer runs before the body, even if the body never reads it.
    case swiftLetValue(String, StateExpr, StateExpr)
    case letIn([LocalOperator], StateExpr)
    /// A `switch` over a value of an enum whose cases carry payloads: one arm for each case, in declaration order.
    /// TLA+ reads it as a `CASE` on the record's tag with a `LET` for each bound payload value. A value read from a
    /// payload where a case pattern has matched (`if case`) has the matching arm alone, and is not read elsewhere.
    case variantSwitch(StateExpr, [StateVariantArm])

    package var isSwiftLetValue: Bool {
        if case .swiftLetValue = self { return true }
        return false
    }
}

/// One arm of a `switch` over an enum whose cases carry payloads: the case, its payload labels (nil when the payload
/// is an unlabelled tuple), a name for each payload value the pattern binds (nil for `_`), and the arm's value.
public struct StateVariantArm: Hashable, Sendable {
    package let variant: CompiledVariantType
    package let declaration: CompiledVariantCase
    public var caseName: String { declaration.name }
    public var labels: [String]? { declaration.labels }
    public let bindings: [String?]
    public let body: StateExpr

    package init(variant: CompiledVariantType, declaration: CompiledVariantCase,
                 bindings: [String?], body: StateExpr) {
        self.variant = variant
        self.declaration = declaration
        self.bindings = bindings
        self.body = body
    }

    package func updating(bindings: [String?], body: StateExpr) -> Self {
        .init(variant: variant, declaration: declaration, bindings: bindings, body: body)
    }
}

extension StateExpr {
    public static func int(_ value: Int) -> StateExpr { .value(.int(value)) }
    public static func bool(_ value: Bool) -> StateExpr { .value(.bool(value)) }

    package static func partialFunctionOverriding(
        _ function: StateExpr,
        key: StateExpr,
        value: StateExpr
    ) -> StateExpr {
        let binder = Self.freshBoundName(
            "__typedPartialFunctionOverrideEntry",
            avoiding: function.freeVariableNames
                .union(key.freeVariableNames)
                .union(value.freeVariableNames)
        )
        return .functionLiteral(
            .union(.domain(function), .setLiteral([key])),
            binder,
            .ifThenElse(
                .equal(.variable(binder), key),
                value,
                .functionApply(function, .variable(binder))
            )
        )
    }

    /// The function without `key`: `[entry \in DOMAIN function \ {key} |-> function[entry]]`.
    package static func functionRemovingKey(_ function: StateExpr, key: StateExpr) -> StateExpr {
        let binder = Self.freshBoundName(
            "__typedFunctionRemovalEntry",
            avoiding: function.freeVariableNames.union(key.freeVariableNames)
        )
        return .functionLiteral(
            .setDifference(.domain(function), .setLiteral([key])),
            binder,
            .functionApply(function, .variable(binder))
        )
    }
}

extension StateExpr: ExpressibleByIntegerLiteral {
    public init(integerLiteral value: Int) { self = .value(.int(value)) }
}

extension StateExpr: ExpressibleByBooleanLiteral {
    public init(booleanLiteral value: Bool) { self = .value(.bool(value)) }
}

extension StateExpr: ExpressibleByStringLiteral {
    public init(stringLiteral value: String) { self = .value(.canonicalSwiftString(value)) }
}

/// Evaluates and records one formal value, then yields TRUE like TLC's PrintT.
public func PrintT<Value: TLAValueType>(_ value: some TypedExpression<Value>) -> Expr<Bool> {
    Expr(.printT(value.stateExpr))
}

/// Prints both operands and returns the second, as specified by TLC's Print operator.
public func Print<Value: TLAValueType, Result: TLAValueType>(
    _ value: some TypedExpression<Value>, returning result: some TypedExpression<Result>
) -> Expr<Result> {
    Expr(.printReturning(value.stateExpr, result.stateExpr))
}
