import SwiftTLA
/// The operation and binding metadata for a compiled expression.
package enum CompiledOperation: Hashable, Sendable {
    case value(CompiledValue)
    case integerSet
    case stringSet
    case typeParameterValues(String)
    case stateVariable(VariableID)
    case boundValue(BinderID)
    case checkingRegister(CheckingRegisterID)
    case setCheckingRegister(CheckingRegisterID)
    case checkingLevel
    case checkingDiameter
    case controlLocation(ControlLocationID)
    case operatorReference(OperatorID)
    case add
    case subtract
    case multiply
    case divide
    case modulo
    case swiftQuotient
    case swiftRemainder
    case negate
    case assertView(FormalValueShape)
    case nextState
    case stutteringStep
    case convert
    case integerDivide
    case equal
    case notEqual
    case lessThan
    case lessOrEqual
    case greaterThan
    case greaterOrEqual
    case and
    case or
    case not
    case ifThenElse
    case printT
    case printReturning
    case setLiteral
    case `in`
    case subset
    case union
    case intersection
    case setDifference
    case cardinality
    case setFilter(BinderID)
    case setMap(BinderID)
    case powerSet
    case sequenceSet
    case unionAll
    case integerRange
    case tupleLiteral
    case tupleAccess(Int)
    case tupleDynamicAccess
    case tupleLength
    case tupleAppend
    case tupleHead
    case tupleTail
    case tupleConcatenate
    case tupleRemoving
    case tuplePrefix
    case tupleReplacing
    case tupleSwapping
    case sequenceSelect(BinderID)
    case recordLiteral([String])
    /// The record of a declared enum case. Its operands are the case's `recordFields`, the tag first.
    indirect case variantLiteral(CompiledVariantCase)
    case recordAccess(String)
    case domain
    case functionLiteral(BinderID)
    case functionApply
    case except
    indirect case caseExpr(CompiledCase)
    case forAll(BinderID)
    case exists(BinderID)
    case choose(BinderID)
    case enabledAction(ActionID)
    case sequenceFromSet
    case sequenceFromFunction
    case setSum
    case functionSet
    case randomSubset
    case randomElement
    indirect case foldFunction(CompiledFold)
    case letValue(BinderID, eager: Bool = false)
    case call(ResolvedFunctionID)
    case checkedCall(CheckedOperatorCall, origin: OperatorID?, operatorParameters: Set<OperatorID>)
    case operatorApplication(CompiledFormalOperator, [CompiledFormalCallArgument])
    case letIn([OperatorID])
    indirect case variantSwitch(CompiledVariantSwitch)

    package var diagnosticName: String {
        Mirror(reflecting: self).children.first?.label ?? String(describing: self)
    }

    /// Strict operand order is shared by formal evaluation and native generation.
    package var evaluatesRightOperandFirst: Bool {
        switch self {
        case .divide, .integerDivide, .modulo, .in, .functionApply: true
        default: false
        }
    }
}

/// One expression representation from lowering through checking and backend execution.
/// Checking fills the result type and records explicit conversions.
package struct IRExpr: Hashable, Sendable {
    private final class Occurrence: Sendable {}
    // Copies share identity; the token owns no expression children.
    private let identity = Occurrence()
    package enum GuardObservation: Hashable, Sendable {
        case authoredArm(Int)
        case queueCapacity
    }

    package private(set) var guardObservation: GuardObservation?
    package var authoredArmOffset: Int? {
        guard case .authoredArm(let offset) = guardObservation else { return nil }
        return offset
    }
    package let operation: CompiledOperation
    package let resultType: CompiledValueType
    private let operands: [Self]

    /// The direct operand expressions, in the order of `forEachStructuralOperand` and without their roles.
    ///
    /// Use it in a walk that treats every operand alike, and to index an operation whose operand count is fixed.
    /// Do not index it for a CASE, a fold or a variant switch: there a position does not say whether an operand is
    /// a condition, a result or OTHER. Read the structured operation, or `forEachStructuralOperand`, instead.
    /// It omits the arguments of an `operatorApplication`, which the operation holds, and the definitions of a
    /// `letIn`, which the operator table holds.
    package var children: [Self] {
        switch operation {
        case .caseExpr, .foldFunction, .variantSwitch:
            var projected: [Self] = []
            forEachStructuralOperand { _, expression in projected.append(expression) }
            return projected
        default: return operands
        }
    }

    package init(operation: CompiledOperation, resultType: CompiledValueType = .unknown,
         children: [Self]) {
        self.operation = operation
        self.resultType = resultType
        operands = children
    }

    enum OperandRole: Hashable {
        case ordinary(Int)
        case selection(CompiledCase.OperandRole)
        case fold(CompiledFold.OperandRole)
        case variant(CompiledVariantSwitch.OperandRole)
    }

    func forEachStructuralOperand(reversed: Bool = false, _ visit: (OperandRole, Self) throws -> Void) rethrows {
        switch operation {
        case .caseExpr(let selection):
            try selection.forEachOperand(reversed: reversed) { try visit(.selection($0), $1) }
        case .foldFunction(let fold):
            try fold.forEachOperand(reversed: reversed) { try visit(.fold($0), $1) }
        case .variantSwitch(let selection):
            try selection.forEachOperand(reversed: reversed) { try visit(.variant($0), $1) }
        default:
            for offset in operands.indices {
                let index = reversed ? operands.count - 1 - offset : offset
                try visit(.ordinary(index), operands[index])
            }
        }
    }

    /// Whether the operation selects one of several values, so that every value takes the type of the whole.
    var isSelection: Bool {
        switch operation {
        case .caseExpr, .variantSwitch: true
        default: false
        }
    }

    /// Rebuild the structured operands using the roles exposed by the structural walk.
    func mapStructuredOperands(_ rewrite: (OperandRole, Self) throws -> Self) rethrows -> Self? {
        let mapped: CompiledOperation
        switch operation {
        case .caseExpr(let selection):
            mapped = try .caseExpr(selection.mapOperands { try rewrite(.selection($0), $1) })
        case .foldFunction(let fold):
            mapped = try .foldFunction(fold.mapOperands { try rewrite(.fold($0), $1) })
        case .variantSwitch(let selection):
            mapped = try .variantSwitch(selection.mapOperands { try rewrite(.variant($0), $1) })
        default: return nil
        }
        return .init(operation: mapped, resultType: resultType, children: [])
    }

    /// Validate the shape before a compiler pass indexes or ignores any child.
    func validateOperandArity() throws {
        let expected: Int
        switch operation {
        case .value, .integerSet, .stringSet, .typeParameterValues, .stateVariable, .boundValue,
             .checkingRegister, .checkingLevel, .checkingDiameter, .controlLocation, .operatorReference,
             .operatorApplication, .caseExpr, .foldFunction, .variantSwitch:
            expected = 0
        case .setCheckingRegister, .negate, .assertView, .nextState, .convert, .not, .printT, .cardinality,
             .powerSet, .sequenceSet, .unionAll, .tupleAccess, .tupleLength, .tupleHead, .tupleTail,
             .recordAccess, .domain, .sequenceFromSet, .sequenceFromFunction, .randomElement, .letIn:
            expected = 1
        case .add, .subtract, .multiply, .divide, .modulo, .swiftQuotient, .swiftRemainder, .stutteringStep, .integerDivide, .equal,
             .notEqual, .lessThan, .lessOrEqual, .greaterThan, .greaterOrEqual, .and, .or, .printReturning,
             .in, .subset, .union, .intersection, .setDifference, .setFilter, .setMap, .integerRange,
             .tupleDynamicAccess, .tupleAppend, .tupleConcatenate, .tupleRemoving, .tuplePrefix, .sequenceSelect,
             .functionLiteral, .functionApply, .forAll, .exists, .choose, .setSum, .functionSet, .randomSubset, .letValue:
            expected = 2
        case .ifThenElse, .tupleReplacing, .tupleSwapping, .except:
            expected = 3
        case .recordLiteral(let fields): expected = fields.count
        case .variantLiteral(let declared):
            guard operands.first?.computation.operation == .value(.string(declared.tag)) else {
                throw CompiledValueType.diagnostic("expression.variantLiteral", "the tag does not name the case \(declared.name)")
            }
            expected = declared.recordFieldNames.count
        case .checkedCall(let annotation, _, _): expected = annotation.parameters.count
        case .enabledAction:
            guard children.count <= 1 else {
                throw CompiledValueType.diagnostic("expression.enabledAction", "expected at most one operand, found \(children.count)")
            }
            return
        case .setLiteral, .tupleLiteral, .call:
            return
        }
        guard operands.count == expected else {
            throw CompiledValueType.diagnostic("expression.\(operation.diagnosticName)",
                "expected \(expected) operands, found \(operands.count)")
        }
    }

    /// Validate the representations on the resolved occurrence and its resolved child.
    func validateResolvedConversion(from source: Self, in types: CompiledTypeContext,
                                    checks: inout [ResolvedProjectionPair: ResolvedReadProjection]) throws {
        guard types.canProjectRead(source.resultType, to: resultType, checks: &checks) else {
            throw CompiledValueType.diagnostic("conversion",
                "cannot convert checked \(source.resultType.swiftType) to \(resultType.swiftType)")
        }
    }

    func recordingGuard(_ observation: GuardObservation?) -> Self {
        var copy = self
        copy.guardObservation = observation
        return copy
    }

    package func hasSameOccurrence(as other: Self) -> Bool {
        identity === other.identity
    }

    /// The operation before its explicit representation conversion.
    package var computation: Self {
        if case .convert = operation { return children[0] }
        return self
    }

    package var computationType: CompiledValueType { computation.resultType }

    /// A direct function-space membership test can avoid enumerating the space.
    /// Keep explicit representation conversions on their normal evaluation path.
    package var functionSpaceMembership: (candidate: Self, domain: Self, range: Self)? {
        guard case .in = operation, children.count == 2,
              case .functionSet = children[1].operation else { return nil }
        let space = children[1]
        return (children[0], space.children[0], space.children[1])
    }

    /// Recognizes Boolean constants without evaluating state reads or fallible operations.
    package var booleanConstant: Bool? {
        var expression = self
        var inverted = false
        while case .not = expression.operation {
            expression = expression.children[0]
            inverted.toggle()
        }
        guard case .value(.boolean(let value)) = expression.operation else { return nil }
        return inverted ? !value : value
    }

    package static func == (lhs: Self, rhs: Self) -> Bool { lhs.identity === rhs.identity }
    package func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(identity)) }
}

extension IRExpr {
    package var referencedOperator: OperatorID? {
        guard case .operatorReference(let id) = operation else { return nil }
        return id
    }

    package static func value(_ value: CompiledValue) -> Self {
        .init(operation: .value(value), children: [])
    }
    package static func stateVariable(_ id: VariableID) -> Self {
        .init(operation: .stateVariable(id), children: [])
    }
    package static func boundValue(_ id: BinderID) -> Self {
        .init(operation: .boundValue(id), children: [])
    }
    package static func controlLocation(_ id: ControlLocationID) -> Self {
        .init(operation: .controlLocation(id), children: [])
    }
    package static func operatorReference(_ id: OperatorID) -> Self {
        .init(operation: .operatorReference(id), children: [])
    }
    /// Membership in these domains needs only the candidate’s shape.
    var literalSetValue: Set<CompiledValue>? {
        if case .value(.set(let members)) = operation { return members }
        return literalSetMembers.map { Set($0) }
    }

    var symbolicMemberShape: FormalValueShape? {
        switch operation {
        case .integerSet: return .integer
        case .stringSet: return .string
        case .assertView(.set(let member)):
            // A view can describe a larger domain. Only the exact literal members authorize this shortcut.
            guard case .finite(_, let expected) = member else { return nil }
            guard let actual = children[0].literalSetValue else { return nil }
            return actual == Set(expected.map(CompiledValue.init(formal:))) ? member : nil
        case .powerSet: return children[0].symbolicMemberShape.map(FormalValueShape.set)
        case .sequenceSet: return children[0].symbolicMemberShape.map(FormalValueShape.sequence)
        default: return nil
        }
    }

    package static func assertView(_ value: Self, _ shape: FormalValueShape) -> Self {
        // This view describes the domain exactly. Keep symbolic domains such as Int and STRING unevaluated.
        if case .set(let member) = shape, value.symbolicMemberShape == member { return value }
        return .init(operation: .assertView(shape), children: [value])
    }
    package static func ifThenElse(_ condition: Self, _ then: Self, _ otherwise: Self) -> Self {
        .init(operation: .ifThenElse, children: [condition, then, otherwise])
    }
    package static func printT(_ value: Self) -> Self {
        .init(operation: .printT, children: [value])
    }
    package static func setLiteral(_ members: [Self]) -> Self {
        .init(operation: .setLiteral, children: members)
    }
    package static func setFilter(_ domain: Self, _ binder: BinderID, _ predicate: Self) -> Self {
        .init(operation: .setFilter(binder), children: [domain, predicate])
    }
    package static func setMap(_ value: Self, _ binder: BinderID, _ domain: Self) -> Self {
        .init(operation: .setMap(binder), children: [value, domain])
    }
    package static func integerRange(_ lowerBound: Self, _ upperBound: Self) -> Self {
        .init(operation: .integerRange, children: [lowerBound, upperBound])
    }
    package static func tupleLiteral(_ elements: [Self]) -> Self {
        .init(operation: .tupleLiteral, children: elements)
    }
    package static func tupleAccess(_ tuple: Self, _ index: Int) -> Self {
        .init(operation: .tupleAccess(index), children: [tuple])
    }
    package static func sequenceSelect(_ sequence: Self, _ binder: BinderID, _ predicate: Self) -> Self {
        .init(operation: .sequenceSelect(binder), children: [sequence, predicate])
    }
    package static func recordLiteral(_ fields: [CompiledRecordEntry], type: CompiledValueType = .unknown) -> Self {
        .init(operation: .recordLiteral(fields.map(\.name)), resultType: type, children: fields.map(\.value))
    }
    package static func recordAccess(_ record: Self, _ field: String) -> Self {
        .init(operation: .recordAccess(field), children: [record])
    }
    package static func functionLiteral(_ domain: Self, _ binder: BinderID, _ value: Self) -> Self {
        .init(operation: .functionLiteral(binder), children: [domain, value])
    }
    package static func sequenceFromFunction(_ function: Self) -> Self {
        .init(operation: .sequenceFromFunction, children: [function])
    }
    package static func except(_ function: Self, _ key: Self, _ value: Self) -> Self {
        .init(operation: .except, children: [function, key, value])
    }
    package static func caseExpr(_ first: CompiledCaseBranch, _ remaining: [CompiledCaseBranch], otherwise: Self?) -> Self {
        .init(operation: .caseExpr(.init(first: first, remaining: remaining, otherwise: otherwise)), children: [])
    }
    package static func forAll(_ domain: Self, _ binder: BinderID, _ predicate: Self) -> Self {
        .init(operation: .forAll(binder), children: [domain, predicate])
    }
    package static func exists(_ domain: Self, _ binder: BinderID, _ predicate: Self) -> Self {
        .init(operation: .exists(binder), children: [domain, predicate])
    }
    package static func choose(_ domain: Self, _ binder: BinderID, _ predicate: Self,
                               preferredType: CompiledValueType = .unknown) -> Self {
        .init(operation: .choose(binder), resultType: preferredType, children: [domain, predicate])
    }
    package static func enabledAction(_ id: ActionID) -> Self {
        .init(operation: .enabledAction(id), children: [])
    }
    package static func operatorApplication(_ operation: CompiledFormalOperator, _ arguments: [CompiledFormalCallArgument]) -> Self {
        .init(operation: .operatorApplication(operation, arguments), children: [])
    }
    package static func letValue(_ binder: BinderID, _ value: Self, _ body: Self, eager: Bool = false) -> Self {
        .init(operation: .letValue(binder, eager: eager), children: [value, body])
    }
    package static func letIn(_ declarations: [OperatorID], _ body: Self) -> Self {
        .init(operation: .letIn(declarations), children: [body])
    }
}
