// swiftlint:disable identifier_name

public struct FiniteDomain<Value: FiniteTLAValueDomain>: TypedExpression {
    public typealias ExpressionValue = SetExpr<Value>
    fileprivate let values: [Value]

    public init() {
        values = Value.finiteValues
    }

    public init(_ values: [Value]) {
        self.values = values
    }

    public var stateExpr: StateExpr {
        if let issue = Value.sourceIssue { return .sourceIssue(issue) }
        return .setLiteral(values.map(\.stateExpr))
    }

    public var expr: Expr<SetExpr<Value>> { Expr(stateExpr) }

    public var members: [Value] {
        values
    }
}

extension FiniteDomain: Sequence {
    public func makeIterator() -> Array<Value>.Iterator {
        values.makeIterator()
    }
}

extension FiniteTLAValueDomain {
    public static var all: FiniteDomain<Self> {
        FiniteDomain()
    }
}

extension FiniteDomain {
    /// The declared members before the current process member.
    ///
    /// The declaration order is the formal order. This gives an ordered
    /// process algorithm an explicit, finite set whose elements retain typed
    /// formal values.
    public func members(before current: some TypedExpression<Value>) -> Expr<SetExpr<Value>> {
        var preceding = Expr<SetExpr<Value>>(.setLiteral([]))
        for (index, candidate) in values.enumerated().reversed() {
            let earlier = Expr<SetExpr<Value>>(
                .setLiteral(values.prefix(index).map { .value($0.tlaValue) })
            )
            preceding = If(
                current == candidate,
                then: earlier,
                else: preceding
            )
        }
        return preceding
    }
}

@dynamicMemberLookup
public struct ProcessIdentifier<Value: TLAValueType>: TypedExpression {
    fileprivate let expression: StateExpr

    public var stateExpr: StateExpr {
        expression
    }

    /// The current process identifier as a typed formal expression.
    public var expr: Expr<Value> {
        Expr(expression)
    }

}

/// A value bound for one atomic `With` body.
///
/// It carries a scoped formal action binding while the algorithm IR is built.
@dynamicMemberLookup
public struct WithValue<Value: TLAValueType>: TypedExpression {
    let expression: StateExpr

    public var stateExpr: StateExpr { expression }

    public var expr: Expr<Value> { Expr(expression) }

}

extension FormalDictionaryValue {
    public static func mapping<Domain: FormalSetValue>(
        over domain: some TypedExpression<Domain>,
        file: StaticString = #fileID, line: UInt = #line, column: UInt = #column,
        _ body: (WithValue<Key>) -> Value
    ) -> Expr<Self> where Domain.Element == Key {
        mapping(over: domain, file: file, line: line, column: column) { key in Expr(body(key)) }
    }

    public static func mapping<Domain: FormalSetValue, Result: TypedExpression<Value>>(
        over domain: some TypedExpression<Domain>,
        file: StaticString = #fileID, line: UInt = #line, column: UInt = #column,
        _ body: (WithValue<Key>) -> Result
    ) -> Expr<Self> where Domain.Element == Key {
        let binding = generatedBinderName(file: file, line: line, column: column)
        return Expr(.functionLiteral(domain.stateExpr, binding,
            body(WithValue(expression: .variable(binding))).stateExpr))
    }
}

extension Function where Domain: FiniteTLAValueDomain {
    /// Builds a total finite formal function from a concrete typed value.
    public static func mapping(
        file: StaticString = #fileID, line: UInt = #line, column: UInt = #column,
        _ body: (WithValue<Domain>) -> Range
    ) -> Expr<Self> {
        mapping(file: file, line: line, column: column) { key in Expr(body(key)) }
    }

    /// Builds a total finite formal function from an expression over each key.
    ///
    /// This is useful for dependent initial state: the body may read an
    /// earlier shared variable. Its executable meaning is the returned typed
    /// expression.
    public static func mapping<Result: TypedExpression<Range>>(
        file: StaticString = #fileID, line: UInt = #line, column: UInt = #column,
        _ body: (WithValue<Domain>) -> Result
    ) -> Expr<Self> {
        let binding = generatedBinderName(file: file, line: line, column: column)
        let key = WithValue<Domain>(expression: .variable(binding))
        return Expr<Self>(.functionLiteral(
            .setLiteral(Domain.tlaValues.map(StateExpr.value)),
            binding,
            body(key).stateExpr
        ))
    }
}

@dynamicMemberLookup
public struct AlgorithmLValue<Value: TLAValueType>: TypedExpression {
    fileprivate let model: AlgorithmLValueModel
    fileprivate var sourceIssue: SourceModelIssue? = nil
    public var stateExpr: StateExpr { sourceIssue.map(StateExpr.sourceIssue) ?? model.expression }
    public var expr: Expr<Value> { Expr(stateExpr) }
}

/// One formal parameter in a bounded PlusCal statement macro.
///
/// Its body is substituted into the surrounding `Do` block before the
/// algorithm lowers.
@dynamicMemberLookup
public struct MacroParameter<Value: TLAValueType>: TypedExpression {
    fileprivate let name: String

    public var stateExpr: StateExpr { .variable(name) }
    public var expr: Expr<Value> { Expr(stateExpr) }

    public var algorithmLValue: AlgorithmLValue<Value> {
        AlgorithmLValue(model: .root(name))
    }
}

/// A typed formal input of a PlusCal procedure.
@dynamicMemberLookup
public struct ProcedureParameter<Value: TLAValueType>: TypedExpression {
    fileprivate let name: String
    public var stateExpr: StateExpr { .variable(name) }
    public var expr: Expr<Value> { Expr(stateExpr) }
    public var algorithmLValue: AlgorithmLValue<Value> { AlgorithmLValue(model: .root(name)) }
}

/// A PlusCal statement macro.
///
/// Declare it inside `Algorithm`, then call it inside a `Do` body. The macro
/// expands to formal statements in the same atomic step.
public struct StatementMacro<Arguments: Sendable>: Sendable {
    private let parameterNames: [String]
    private let statements: [AlgorithmStatementModel]

    fileprivate init(parameterNames: [String], statements: [AlgorithmStatementModel]) {
        self.parameterNames = parameterNames
        self.statements = AlgorithmStatementModel.plusCalMacroBody(statements)
    }

    public func callAsFunction() -> [StepStatement] where Arguments == Void {
        expand([])
    }

    /// Arguments retain the declaration's types through substitution.
    /// Assigned parameters still require variable expressions.
    public func callAsFunction(_ argument: some TypedExpression<Arguments>) -> [StepStatement]
    where Arguments: TLAValueType {
        expand([argument.stateExpr])
    }

    public func callAsFunction<First: TLAValueType, Second: TLAValueType>(
        _ first: some TypedExpression<First>, _ second: some TypedExpression<Second>
    ) -> [StepStatement] where Arguments == (First, Second) {
        expand([first.stateExpr, second.stateExpr])
    }

    private func expand(_ arguments: [StateExpr]) -> [StepStatement] {
        let arguments = Dictionary(uniqueKeysWithValues: zip(parameterNames, arguments))
        return statements.map {
            StepStatement(model: $0.expandingStatementMacro(arguments))
        }
    }
}

/// Declares a one-argument PlusCal statement macro.
public func Macro<Value: TLAValueType>(
    @DoBuilder _ body: (MacroParameter<Value>) -> [StepStatement]
) -> StatementMacro<Value> {
    let parameterName = "__pcal_macro_parameter"
    return StatementMacro(
        parameterNames: [parameterName],
        statements: body(MacroParameter(name: parameterName)).map(\.model)
    )
}

/// Declares a two-argument PlusCal statement macro. Both parameters remain
/// formal handles until expansion inside the caller's atomic `Do` block.
public func Macro<First: TLAValueType, Second: TLAValueType>(
    @DoBuilder _ body: (MacroParameter<First>, MacroParameter<Second>) -> [StepStatement]
) -> StatementMacro<(First, Second)> {
    let firstName = "__pcal_macro_parameter_0"
    let secondName = "__pcal_macro_parameter_1"
    return StatementMacro(
        parameterNames: [firstName, secondName],
        statements: body(MacroParameter(name: firstName), MacroParameter(name: secondName)).map(\.model)
    )
}

/// Declares a parameterless PlusCal statement macro.
public func Macro(@DoBuilder _ body: () -> [StepStatement]) -> StatementMacro<Void> {
    StatementMacro(parameterNames: [], statements: body().map(\.model))
}

/// A typed handle for an authored State field.
@dynamicMemberLookup
public struct SharedVariable<Value: TLAValueType>: TypedExpression {
    fileprivate let name: String
    fileprivate let initialization: VariableInitialization
    fileprivate let displayLabel: String?

    fileprivate init(name: String, initialization: VariableInitialization, displayLabel: String? = nil) {
        self.name = name
        self.initialization = initialization
        self.displayLabel = displayLabel
    }

    fileprivate init(name: String, initial: Value, displayLabel: String? = nil) {
        self.init(
            name: name,
            initialization: initial.sourceIssue.map { .expression(.sourceIssue($0)) } ?? .value(initial.tlaValue),
            displayLabel: displayLabel
        )
    }

    public var stateExpr: StateExpr { .variable(name) }

    /// The typed expression for the current formal value.
    public var expr: Expr<Value> { Expr(stateExpr) }

    public var algorithmLValue: AlgorithmLValue<Value> {
        AlgorithmLValue(model: .root(name))
    }

    @discardableResult
    public func becomes(_ value: Value) -> ActionExpr {
        .assign(.named(name), value.stateExpr)
    }

    @discardableResult
    public func becomes(_ value: some TypedExpression<Value>) -> ActionExpr {
        .assign(.named(name), value.stateExpr)
    }

    public var stays: ActionExpr { .unchanged(.named(name)) }
}

/// A typed process-local algorithm variable.
///
/// Declare it through the scope supplied by `Each` or `Procedure`.
@dynamicMemberLookup
public struct LocalVariable<Value: TLAValueType>: TypedExpression {
    fileprivate let name: String
    fileprivate let initialization: VariableInitialization
    fileprivate let displayLabel: String?
    fileprivate let exposed: Bool

    fileprivate init(name: String, initialization: VariableInitialization, displayLabel: String? = nil,
                     exposed: Bool = false) {
        self.name = name
        self.initialization = initialization
        self.displayLabel = displayLabel
        self.exposed = exposed
    }

    fileprivate init(name: String, initial: Value, displayLabel: String? = nil, exposed: Bool = false) {
        self.init(
            name: name,
            initialization: initial.sourceIssue.map { .expression(.sourceIssue($0)) } ?? .value(initial.tlaValue),
            displayLabel: displayLabel,
            exposed: exposed
        )
    }

    fileprivate init(name: String, initial: some TypedExpression<Value>, displayLabel: String? = nil,
                     exposed: Bool = false) {
        self.init(
            name: name,
            initialization: .expression(initial.stateExpr),
            displayLabel: displayLabel,
            exposed: exposed
        )
    }

    fileprivate init<Domain: FormalSetValue>(name: String, in values: some TypedExpression<Domain>,
                                             displayLabel: String? = nil, exposed: Bool = false)
    where Domain.Element == Value {
        self.init(name: name, initialization: .memberOf(values.stateExpr), displayLabel: displayLabel,
                  exposed: exposed)
    }

    public var stateExpr: StateExpr { .variable(name) }

    /// The typed expression for the current process-local formal value.
    public var expr: Expr<Value> { Expr(stateExpr) }

    /// Views this process-local declaration as the total function over its
    /// process family for properties such as `Range(ops)`.
    public func family<Process: TLAValueType & Hashable>(
        for _: Process.Type
    ) -> Expr<[Process: Value]> {
        Expr(.processLocalFamily(name))
    }

    public var algorithmLValue: AlgorithmLValue<Value> {
        AlgorithmLValue(model: .root(name))
    }

    @discardableResult
    public func becomes(_ value: Value) -> ActionExpr {
        .assign(.named(name), value.stateExpr)
    }

    @discardableResult
    public func becomes(_ value: some TypedExpression<Value>) -> ActionExpr {
        .assign(.named(name), value.stateExpr)
    }

    public var stays: ActionExpr { .unchanged(.named(name)) }
}

/// Scheduling policy for one `Each` process family.
///
/// `.weak` is the PlusCal `fair process` spelling. The lowerer emits one
/// obligation per process identifier over its eligible atomic-step disjunction.
public struct ProcessFairness: Sendable {
    fileprivate let model: AlgorithmFairness
    fileprivate let excludedLabels: [AlgorithmLabelModel]

    private init(model: AlgorithmFairness, excludedLabels: [AlgorithmLabelModel] = []) {
        self.model = model
        self.excludedLabels = excludedLabels
    }

    public static let none = Self(model: .none)
    public static let weak = Self(model: .weak)
    public static let strong = Self(model: .strong)

    public static func weak<Label: CaseIterable & RawRepresentable & Sendable>(
        excluding labels: [Label]
    ) -> Self where Label.RawValue == String {
        Self(model: .weak, excludedLabels: labels.map { .init(name: $0.rawValue) })
    }

    public static func strong<Label: CaseIterable & RawRepresentable & Sendable>(
        excluding labels: [Label]
    ) -> Self where Label.RawValue == String {
        Self(model: .strong, excludedLabels: labels.map { .init(name: $0.rawValue) })
    }
}

/// Scheduling policy for a sequential `Algorithm` body.
///
/// `.weak` preserves scalar control state and lowers to `WF(Next)`.
public enum SequentialAlgorithmFairness: Sendable, Equatable {
    case none
    case weak
}

extension Var {
    public var algorithmLValue: AlgorithmLValue<T> {
        AlgorithmLValue(model: .root(name))
    }
}

public struct AlgorithmElement: Sendable {
    fileprivate let model: AlgorithmComponentModel
    fileprivate var processInitialStates: [InitialStatesDecl] = []
    fileprivate var processValidations: [ValidationDeclaration] = []
    fileprivate var validation: ValidationDeclaration?
    fileprivate var initialStates: InitialStatesDecl?
}

public struct AtomicStep: SpecComponent {
    package let model: AlgorithmStepModel
    package let bindings: [ActionBinding]

    public var enabled: Expr<Bool> { Expr(.enabledAction(model.label.name)) }

    /// Whether this one-argument action has a successor for the given domain member.
    public func isEnabled<Value>(for argument: some TypedExpression<Value>) -> Expr<Bool> {
        Expr(.enabledAction(model.label.name, argument: argument.stateExpr))
    }

    package init(model: AlgorithmStepModel, bindings: [ActionBinding] = []) {
        self.model = model
        self.bindings = bindings
    }
}

private extension SharedVariable {
    func specificationDeclaration(tlaName: String?) -> VarDecl {
        VarDecl(name, initialization: initialization, tlaName: tlaName, displayLabel: displayLabel,
            generatedSwiftType: swiftSurfaceTypeName(for: Value.self))
    }
}

/// The starting value or possible starting values of one authored field.
public struct FieldInitialValue<Value: TLAValueType>: Sendable {
    fileprivate let initialization: VariableInitialization

    public static func value(_ value: some TypedExpression<Value>) -> Self {
        Self(initialization: .expression(value.stateExpr))
    }

    public static func oneOf<Domain: FormalSetValue>(_ domain: some TypedExpression<Domain>) -> Self
    where Domain.Element == Value {
        Self(initialization: .memberOf(domain.stateExpr))
    }

    /// A function space supplies the same keys and values to a formal dictionary field.
    public static func oneOf<Key: FormalCollectionElement & Hashable, Element: FormalCollectionElement>(
        _ domain: some TypedExpression<SetExpr<[Key: Element]>>
    ) -> Self where Value == FormalDictionary<Key, Element> {
        Self(initialization: .memberOf(domain.stateExpr))
    }
}

public final class SpecificationScope {
    var declarations: [VarDecl] = []
    var parameters: [ModelParameterDeclaration] = []
    var checkingRegisters: [CheckingRegisterDeclaration] = []

    init() {}

    public var checkingLevel: Expr<Int> { Expr(.checkingLevel) }
    public var checkingDiameter: Expr<Int> { Expr(.checkingDiameter) }

    public func checkingRegister<Value: TLAValueType>(
        as: Value.Type, initial: some TypedExpression<Value>, _name: String = "",
        _sourceOffset: Int? = nil, _sourceLength: Int = 0
    ) -> CheckingRegister<Value> {
        let reference = CheckingRegisterReference(name: _name,
            sourceOffset: _sourceOffset, sourceLength: _sourceLength)
        checkingRegisters.append(.init(reference: reference,
            swiftType: swiftSurfaceTypeName(for: Value.self), initial: initial.stateExpr))
        return CheckingRegister(reference: reference)
    }

    public func parameter<Value: TLAValueType, Domain: FormalSetValue>(
        tlaName: String? = nil, as: Value.Type, in domain: some TypedExpression<Domain>, label: String? = nil, _name: String = "",
        _sourceOffset: Int? = nil, _sourceLength: Int = 0
    ) -> ModelParameter<Value> where Domain.Element == Value {
        declareParameter(_name, tlaName: tlaName, label: label, domain: domain.stateExpr,
            sourceOffset: _sourceOffset, sourceLength: _sourceLength)
    }

    public func parameter(tlaName: String? = nil, as: Int.Type, in domain: ClosedRange<Int>, label: String? = nil, _name: String = "",
        _sourceOffset: Int? = nil, _sourceLength: Int = 0) -> ModelParameter<Int> {
        declareParameter(_name, tlaName: tlaName, label: label, domain: .integerRange(.int(domain.lowerBound), .int(domain.upperBound)),
            sourceOffset: _sourceOffset, sourceLength: _sourceLength)
    }

    public func parameter(tlaName: String? = nil, as: Bool.Type, label: String? = nil, _name: String = "",
        _sourceOffset: Int? = nil, _sourceLength: Int = 0) -> ModelParameter<Bool> {
        declareParameter(_name, tlaName: tlaName, label: label, domain: .setLiteral([.value(.bool(false)), .value(.bool(true))]),
            sourceOffset: _sourceOffset, sourceLength: _sourceLength)
    }

    private func declareParameter<Value: TLAValueType>(_ name: String, tlaName: String?, label: String?, domain: StateExpr,
        sourceOffset: Int?, sourceLength: Int) -> ModelParameter<Value> {
        let reference = ParameterReference(name: name, tlaName: tlaName, displayLabel: label,
            sourceOffset: sourceOffset, sourceLength: sourceLength)
        parameters.append(.init(reference: reference, swiftType: swiftSurfaceTypeName(for: Value.self), domain: domain))
        return ModelParameter(reference: reference)
    }

    @_documentation(visibility: internal)
    public func _registerField<Value>(
        _ name: String, tlaName: String?, label: String?, initial: FieldInitialValue<Value>
    ) -> SharedVariable<Value> {
        registerField(SharedVariable(name: name, initialization: initial.initialization, displayLabel: label), tlaName: tlaName)
    }

    @_documentation(visibility: internal)
    public func _registerField<Value>(
        _ name: String, tlaName: String?, label: String?, fixedValue: Value
    ) -> SharedVariable<Value> {
        registerField(SharedVariable(name: name, initial: fixedValue, displayLabel: label), tlaName: tlaName)
    }

    private func registerField<Value>(_ variable: SharedVariable<Value>, tlaName: String?) -> SharedVariable<Value> {
        declarations.append(variable.specificationDeclaration(tlaName: tlaName))
        return variable
    }
}

public final class AlgorithmScope {
    init() {}
}

public final class ProcessScope {
    fileprivate var declarations: [AlgorithmElement] = []

    init() {}

    public func localVar<Value: TLAValueType>(
        _name name: String = "",
        label: String? = nil,
        initial: Value,
        exposed: Bool = false
    ) -> LocalVariable<Value> {
        let variable = LocalVariable(name: name, initial: initial, displayLabel: label, exposed: exposed)
        declarations.append(localDeclaration(variable))
        return variable
    }

    public func localVar<Value: TLAValueType>(_name name: String = "", label: String? = nil,
                                               initial: some TypedExpression<Value>, exposed: Bool = false)
        -> LocalVariable<Value> {
        let variable = LocalVariable(name: name, initial: initial, displayLabel: label, exposed: exposed)
        declarations.append(localDeclaration(variable))
        return variable
    }

    public func localVar<Domain: FormalSetValue>(
        _name name: String = "", label: String? = nil, in values: some TypedExpression<Domain>,
        exposed: Bool = false
    ) -> LocalVariable<Domain.Element> {
        let variable = LocalVariable(name: name, in: values, displayLabel: label, exposed: exposed)
        declarations.append(localDeclaration(variable))
        return variable
    }
}

public final class ProcedureScope {
    fileprivate var declarations: [AlgorithmElement] = []

    init() {}

    public func localVar<Value: TLAValueType>(
        _name name: String = "",
        label: String? = nil,
        initial: Value
    ) -> LocalVariable<Value> {
        let variable = LocalVariable(name: name, initial: initial, displayLabel: label)
        declarations.append(localDeclaration(variable))
        return variable
    }

    public func localVar<Value: TLAValueType>(_name name: String = "", label: String? = nil, initial: some TypedExpression<Value>) -> LocalVariable<Value> {
        let variable = LocalVariable(name: name, initial: initial, displayLabel: label)
        declarations.append(localDeclaration(variable))
        return variable
    }
}

private func localDeclaration<Value>(_ variable: LocalVariable<Value>) -> AlgorithmElement {
    AlgorithmElement(model: .local(.init(
        root: variable.name,
        initialization: variable.initialization,
        displayLabel: variable.displayLabel,
        swiftTypeName: swiftSurfaceTypeName(for: Value.self),
        exposed: variable.exposed
    )))
}

public struct StepStatement: Sendable {
    fileprivate let model: AlgorithmStatementModel
}

@resultBuilder
public enum AlgorithmBuilder {
    public static func buildBlock(_ components: [AlgorithmElement]...) -> [AlgorithmElement] {
        components.flatMap { $0 }
    }

    public static func buildPartialBlock(first component: [AlgorithmElement]) -> [AlgorithmElement] {
        component
    }

    public static func buildPartialBlock(
        accumulated: [AlgorithmElement],
        next component: [AlgorithmElement]
    ) -> [AlgorithmElement] {
        accumulated + component
    }

    public static func buildOptional(_ component: [AlgorithmElement]?) -> [AlgorithmElement] {
        component ?? []
    }

    public static func buildEither(first component: [AlgorithmElement]) -> [AlgorithmElement] {
        component
    }

    public static func buildEither(second component: [AlgorithmElement]) -> [AlgorithmElement] {
        component
    }

    public static func buildArray(_ components: [[AlgorithmElement]]) -> [AlgorithmElement] {
        components.flatMap { $0 }
    }

    public static func buildExpression(_ component: AlgorithmElement) -> [AlgorithmElement] {
        [component]
    }

    public static func buildExpression(_ component: AtomicStep) -> [AlgorithmElement] {
        guard component.bindings.isEmpty else {
            return [AlgorithmElement(model: .invalidPlacement(.parameterizedStep))]
        }
        return [AlgorithmElement(model: .step(component.model))]
    }

    public static func buildExpression(_ component: InvDecl) -> [AlgorithmElement] {
        [AlgorithmElement(model: .invariant(.init(name: component.name, body: component.body, reference: component.reference)))]
    }

    public static func buildExpression(_ component: ReachableDecl) -> [AlgorithmElement] {
        [AlgorithmElement(model: .reachable(.init(name: component.name, body: component.body, reference: component.reference)))]
    }

    public static func buildExpression(_ component: ValidationDeclaration) -> [AlgorithmElement] {
        [.init(model: .invalidPlacement(.nestedCheckSelection), validation: component)]
    }

    public static func buildExpression(_ component: InitialStatesDecl) -> [AlgorithmElement] {
        [.init(model: .invalidPlacement(.nestedCheckSelection), initialStates: component)]
    }

    public static func buildExpression(_ component: TemporalDecl) -> [AlgorithmElement] {
        [AlgorithmElement(model: .temporal(.init(name: component.name, expr: component.expr, bindings: component.bindings, reference: component.reference)))]
    }

    public static func buildExpression(_ component: FairnessDecl) -> [AlgorithmElement] {
        [AlgorithmElement(model: .invalidPlacement(.genericFairness))]
    }

    public static func buildExpression(_ component: AssumeDecl) -> [AlgorithmElement] {
        [AlgorithmElement(model: .invalidPlacement(.assumption))]
    }

    public static func buildExpression(_ component: ConstraintDecl) -> [AlgorithmElement] {
        [AlgorithmElement(model: .stateConstraint(.init(component.body)))]
    }

    public static func buildExpression(_ component: ActionConstraintDecl) -> [AlgorithmElement] {
        [AlgorithmElement(model: .actionConstraint(.init(component.body)))]
    }

    public static func buildExpression(_ component: FormalOperatorDecl) -> [AlgorithmElement] {
        [AlgorithmElement(model: .formalOperator(component.definition))]
    }
}

/// Bounds the states that TLC retains while it explores this algorithm.
///
/// Put this beside the algorithm state it refers to. It is deliberately named
/// differently from a correctness `Invariant`: a state constraint limits
/// exploration, while an invariant is checked in every retained state.
public func StateConstraint(_ expression: some TypedExpression<Bool>) -> AlgorithmElement {
    AlgorithmElement(model: .stateConstraint(.init(expression.stateExpr)))
}

@resultBuilder
public enum DoBuilder {
    public static func buildBlock(_ statements: [StepStatement]...) -> [StepStatement] {
        statements.flatMap { $0 }
    }

    public static func buildOptional(_ component: [StepStatement]?) -> [StepStatement] {
        component ?? []
    }

    public static func buildEither(first component: [StepStatement]) -> [StepStatement] {
        component
    }

    public static func buildEither(second component: [StepStatement]) -> [StepStatement] {
        component
    }

    public static func buildArray(_ components: [[StepStatement]]) -> [StepStatement] {
        components.flatMap { $0 }
    }

    public static func buildExpression(_ conditional: ConditionalStep) -> [StepStatement] {
        [conditional.ending(with: [])]
    }

    public static func buildExpression(_ statement: StepStatement) -> [StepStatement] {
        [statement]
    }

    public static func buildExpression(_ statements: [StepStatement]) -> [StepStatement] {
        statements
    }
}

public struct Algorithm: Sendable, SpecComponent {
    package private(set) var model: AlgorithmModel
    package private(set) var validations: [ValidationDeclaration] = []
    package private(set) var initialSelections: [InitialStatesDecl] = []

    public init(
        label: String? = nil,
        fairness: SequentialAlgorithmFairness = .none,
        @AlgorithmBuilder _ body: () -> [AlgorithmElement]
    ) {
        preconditionFailure("An unnamed Algorithm must be bound to let inside #spec.")
    }

    public init(
        label: String? = nil,
        fairness: SequentialAlgorithmFairness = .none,
        @AlgorithmBuilder scoped body: (AlgorithmScope) -> [AlgorithmElement]
    ) {
        preconditionFailure("An unnamed Algorithm must be bound to let inside #spec.")
    }

    /// Used by `#spec` after it supplies the enclosing immutable binding name.
    public init(
        _name name: String,
        label: String? = nil,
        fairness: SequentialAlgorithmFairness = .none,
        @AlgorithmBuilder _ body: () -> [AlgorithmElement]
    ) {
        self.init(name, label: label, fairness: fairness, body)
    }

    /// Used by `#spec` after it supplies the enclosing immutable binding name.
    public init(
        _name name: String,
        label: String? = nil,
        fairness: SequentialAlgorithmFairness = .none,
        @AlgorithmBuilder scoped body: (AlgorithmScope) -> [AlgorithmElement]
    ) {
        self.init(name, label: label, fairness: fairness, scoped: body)
    }

    public init(
        _ name: String,
        label: String? = nil,
        fairness: SequentialAlgorithmFairness = .none,
        @AlgorithmBuilder _ body: () -> [AlgorithmElement]
    ) {
        self.init(name: name, label: label, fairness: fairness, elements: body())
    }

    public init(
        _ name: String,
        label: String? = nil,
        fairness: SequentialAlgorithmFairness = .none,
        @AlgorithmBuilder scoped body: (AlgorithmScope) -> [AlgorithmElement]
    ) {
        let scope = AlgorithmScope()
        let bodyElements = body(scope)
        self.init(name: name, label: label, fairness: fairness, elements: bodyElements)
    }

    /// This algorithm without the procedures that no step calls, directly or through another procedure. Like a
    /// definition that the model does not use, such a procedure is accepted and not compiled or exported.
    package func droppingUncalledProcedures() -> Algorithm {
        let procedures = model.procedures
        guard !procedures.isEmpty else { return self }
        func calls(_ statements: [AlgorithmStatementModel]) -> [String] {
            statements.flatMap { statement -> [String] in
                switch statement {
                case .call(let target, _): [target]
                case .letBinding(_, _, let body), .with(_, _, let body), .choose(_, _, let body): calls(body)
                case .ifElse(_, let then, let otherwise), .either(let then, let otherwise): calls(then) + calls(otherwise)
                case .rejected, .when, .assert, .set, .parallel, .goto, .return, .stop, .skip: []
                }
            }
        }
        var pending = model.sequentialSteps.flatMap { calls($0.statements) }
            + model.processes.flatMap { $0.steps.flatMap { calls($0.statements) } }
        var called: Set<String> = []
        while let name = pending.popLast() {
            guard called.insert(name).inserted, let procedure = procedures.first(where: { $0.name == name }) else { continue }
            pending += procedure.steps.flatMap { calls($0.statements) }
        }
        guard procedures.contains(where: { !called.contains($0.name) }) else { return self }
        var copy = self
        copy.model = AlgorithmModel(name: model.name, displayLabel: model.displayLabel,
            sequentialFairness: model.sequentialFairness, components: model.components.filter { component in
                guard case .procedure(let procedure) = component else { return true }
                return called.contains(procedure.name)
            })
        return copy
    }

    private init(name: String, label: String?, fairness: SequentialAlgorithmFairness, elements: [AlgorithmElement]) {
        var components: [AlgorithmComponentModel] = []
        for element in elements {
            validations.append(contentsOf: element.processValidations)
            initialSelections.append(contentsOf: element.processInitialStates)
            if let validation = element.validation { validations.append(validation) }
            else if let initial = element.initialStates { initialSelections.append(initial) }
            else { components.append(element.model) }
        }
        model = .init(name: name, displayLabel: label, sequentialFairness: fairness, components: components)
    }

    package init(model: AlgorithmModel) {
        self.model = model
    }

    package func validate() -> [AlgorithmDiagnostic] {
        AlgorithmValidator.validate(model)
    }

    @discardableResult
    package func requireValid() throws -> Algorithm {
        let diagnostics = validate()
        guard let diagnostic = diagnostics.first else { return self }
        throw diagnostic.compilationDiagnostic(algorithmName: model.name)
    }
}

private func processElement(
    _ elements: [AlgorithmElement],
    make: ([AlgorithmComponentModel]) -> AlgorithmProcessModel
) -> AlgorithmElement {
    let model = make(elements.compactMap { $0.validation == nil && $0.initialStates == nil ? $0.model : nil })
    return .init(model: .process(model), processInitialStates: elements.compactMap(\.initialStates), processValidations: elements.compactMap(\.validation))
}

/// Declares one independently scheduled process identified by a literal or model parameter.
public func Process<ID: TLAValueType>(
    id: some TypedExpression<ID>,
    fairness: ProcessFairness = .none,
    @AlgorithmBuilder _ body: () -> [AlgorithmElement]
) -> AlgorithmElement {
    processElement(body()) { components in .init(
        typeName: swiftSurfaceTypeName(for: ID.self),
        population: .fixed(id.stateExpr),
        fairness: fairness.model,
        components: components,
        fairnessExcludedLabels: fairness.excludedLabels
    ) }
}

/// Declares one independently scheduled process for every member of `domain`.
public func Each<Domain: FormalSetValue>(
    _ domain: some TypedExpression<Domain>,
    fairness: ProcessFairness = .none,
    @AlgorithmBuilder _ body: (ProcessIdentifier<Domain.Element>) -> [AlgorithmElement]
) -> AlgorithmElement {
    process(domain, name: nil, fairness: fairness, body)
}

public func Each<Name: CaseIterable & RawRepresentable & Sendable, Domain: FormalSetValue>(
    _ domain: some TypedExpression<Domain>,
    named name: Name,
    fairness: ProcessFairness = .none,
    @AlgorithmBuilder _ body: (ProcessIdentifier<Domain.Element>) -> [AlgorithmElement]
) -> AlgorithmElement where Name.RawValue == String {
    process(domain, name: name.rawValue, fairness: fairness, body)
}

public func Each<Domain: FormalSetValue>(
    _ domain: some TypedExpression<Domain>,
    fairness: ProcessFairness = .none,
    @AlgorithmBuilder scoped body: (ProcessIdentifier<Domain.Element>, ProcessScope) -> [AlgorithmElement]
) -> AlgorithmElement {
    let scope = ProcessScope()
    let identifier = ProcessIdentifier<Domain.Element>(expression: .currentProcess)
    let components = body(identifier, scope)
    return processElement(scope.declarations + components) { models in .init(
        typeName: swiftSurfaceTypeName(for: Domain.Element.self),
        population: .family(domain.stateExpr),
        fairness: fairness.model,
        components: models,
        fairnessExcludedLabels: fairness.excludedLabels
    ) }
}

public func Each<Name: CaseIterable & RawRepresentable & Sendable, Domain: FormalSetValue>(
    _ domain: some TypedExpression<Domain>,
    named name: Name,
    fairness: ProcessFairness = .none,
    @AlgorithmBuilder scoped body: (ProcessIdentifier<Domain.Element>, ProcessScope) -> [AlgorithmElement]
) -> AlgorithmElement where Name.RawValue == String {
    let scope = ProcessScope()
    let identifier = ProcessIdentifier<Domain.Element>(expression: .currentProcess)
    let components = body(identifier, scope)
    return processElement(scope.declarations + components) { models in .init(
        typeName: swiftSurfaceTypeName(for: Domain.Element.self),
        name: name.rawValue,
        population: .family(domain.stateExpr),
        fairness: fairness.model,
        components: models,
        fairnessExcludedLabels: fairness.excludedLabels
    ) }
}

private func process<Domain: FormalSetValue>(
    _ domain: some TypedExpression<Domain>,
    name: String?,
    fairness: ProcessFairness,
    @AlgorithmBuilder _ body: (ProcessIdentifier<Domain.Element>) -> [AlgorithmElement]
) -> AlgorithmElement {
    let identifier = ProcessIdentifier<Domain.Element>(expression: .currentProcess)
    return processElement(body(identifier)) { models in
        .init(typeName: swiftSurfaceTypeName(for: Domain.Element.self), name: name,
            population: .family(domain.stateExpr), fairness: fairness.model,
            components: models, fairnessExcludedLabels: fairness.excludedLabels)
    }
}

/// Defines one labeled atomic step, independent at specification scope or scheduled inside an algorithm.
///
/// Statements read earlier updates in source order and produce one atomic
/// transition. No intermediate state is visible to another process.
/// Inside an algorithm, the label is the program-counter destination for `Goto`.
public func Do<Name: CaseIterable & RawRepresentable & Sendable>(
    _ label: Name,
    @DoBuilder _ body: () -> [StepStatement]
) -> AtomicStep where Name.RawValue == String {
    AtomicStep(model: AlgorithmStepModel(label: AlgorithmLabelModel(name: label.rawValue), statements: body().map(\.model)))
}

/// Defines an atomic step whose entire body is guarded by `condition`.
public func Do<Name: CaseIterable & RawRepresentable & Sendable>(
    _ label: Name,
    when condition: some TypedExpression<Bool>,
    @DoBuilder _ body: () -> [StepStatement]
) -> AtomicStep where Name.RawValue == String {
    Do(label) {
        Guard(condition)
        body()
    }
}

/// Records field assignments in source order within one atomic step.
@dynamicMemberLookup
public struct StepCopyFields<Fields: GeneratedModelFields>: Sendable {
    fileprivate var statements: [StepStatement] = []

    fileprivate init(_ copies: (inout Self) -> Void) {
        copies(&self)
    }

    public struct IntegerValue: ExpressibleByIntegerLiteral, Sendable {
        fileprivate var expression: StateExpr?

        public init(integerLiteral value: Int) {
            expression = .value(.int(value))
        }

        fileprivate init(field: KeyPath<Fields, Int>) {
            expression = Fields.fieldIdentities[field].map { .variable($0.formalName) }
        }

        public static func += (lhs: inout Self, rhs: Self) {
            guard let left = lhs.expression, let right = rhs.expression else {
                lhs.expression = nil
                return
            }
            lhs.expression = .add(left, right)
        }
    }

    public subscript(dynamicMember field: KeyPath<Fields, Int>) -> IntegerValue {
        get { IntegerValue(field: field) }
        set {
            guard let target = Fields.fieldIdentities[field], let value = newValue.expression else {
                statements.append(StepStatement(model: .rejected(.invalidTarget)))
                return
            }
            statements.append(StepStatement(model: .set(target: .root(target.formalName), value: value)))
        }
    }

    public subscript<Value>(dynamicMember field: KeyPath<Fields, Value>) -> KeyPath<Fields, Value> {
        get { field }
        set {
            let identities = Fields.fieldIdentities
            guard let target = identities[field], let source = identities[newValue] else {
                statements.append(StepStatement(model: .rejected(.invalidTarget)))
                return
            }
            statements.append(StepStatement(model: .copyField(target: target.formalName, source: source.formalName)))
        }
    }
}

/// Writes whole fields from another field of the same type or from an integer literal.
public func Do<Name: CaseIterable & RawRepresentable & Sendable, Fields: GeneratedModelFields>(
    _ label: Name, in _: Fields.Type, _ copies: (inout StepCopyFields<Fields>) -> Void
) -> AtomicStep where Name.RawValue == String {
    Do(label) { StepCopyFields<Fields>(copies).statements }
}

public func Do<Name: CaseIterable & RawRepresentable & Sendable, Fields: GeneratedModelFields>(
    _ label: Name, when condition: some TypedExpression<Bool>, in _: Fields.Type,
    _ copies: (inout StepCopyFields<Fields>) -> Void
) -> AtomicStep where Name.RawValue == String {
    Do(label, when: condition) { StepCopyFields<Fields>(copies).statements }
}

/// Defines an independent action with one typed argument from a finite domain.
public func Do<Name: CaseIterable & RawRepresentable & Sendable, Domain: FormalSetValue>(
    _ label: Name,
    over domain: some TypedExpression<Domain>,
    _name: String = "member",
    @DoBuilder _ body: (Expr<Domain.Element>) -> [StepStatement]
) -> AtomicStep where Name.RawValue == String {
    AtomicStep(model: .init(label: .init(name: label.rawValue),
        statements: body(Expr(.variable(_name))).map(\.model)),
        bindings: [.init(name: _name, domain: domain.stateExpr,
            generatedSwiftType: swiftSurfaceTypeName(for: Domain.Element.self))])
}

/// Defines an independent action over the Cartesian product of two finite domains.
public func Do<Name: CaseIterable & RawRepresentable & Sendable, First: FormalSetValue, Second: FormalSetValue>(
    _ label: Name,
    over first: some TypedExpression<First>,
    _ second: some TypedExpression<Second>,
    _firstName: String = "first",
    _secondName: String = "second",
    @DoBuilder _ body: (Expr<First.Element>, Expr<Second.Element>) -> [StepStatement]
) -> AtomicStep where Name.RawValue == String {
    AtomicStep(model: .init(label: .init(name: label.rawValue),
        statements: body(Expr(.variable(_firstName)), Expr(.variable(_secondName))).map(\.model)),
        bindings: [
            .init(name: _firstName, domain: first.stateExpr,
                generatedSwiftType: swiftSurfaceTypeName(for: First.Element.self)),
            .init(name: _secondName, domain: second.stateExpr,
                generatedSwiftType: swiftSurfaceTypeName(for: Second.Element.self))
        ])
}

/// Defines an independent action over the Cartesian product of three finite domains.
public func Do<Name: CaseIterable & RawRepresentable & Sendable, First: FormalSetValue, Second: FormalSetValue, Third: FormalSetValue>(
    _ label: Name,
    over first: some TypedExpression<First>,
    _ second: some TypedExpression<Second>,
    _ third: some TypedExpression<Third>,
    _firstName: String = "first",
    _secondName: String = "second",
    _thirdName: String = "third",
    @DoBuilder _ body: (Expr<First.Element>, Expr<Second.Element>, Expr<Third.Element>) -> [StepStatement]
) -> AtomicStep where Name.RawValue == String {
    AtomicStep(model: .init(label: .init(name: label.rawValue),
        statements: body(Expr(.variable(_firstName)), Expr(.variable(_secondName)),
            Expr(.variable(_thirdName))).map(\.model)),
        bindings: [
            .init(name: _firstName, domain: first.stateExpr,
                generatedSwiftType: swiftSurfaceTypeName(for: First.Element.self)),
            .init(name: _secondName, domain: second.stateExpr,
                generatedSwiftType: swiftSurfaceTypeName(for: Second.Element.self)),
            .init(name: _thirdName, domain: third.stateExpr,
                generatedSwiftType: swiftSurfaceTypeName(for: Third.Element.self))
        ])
}

/// Repeats a labeled atomic step without a loop condition.
public func Loop<Name: CaseIterable & RawRepresentable & Sendable>(
    _ label: Name,
    @DoBuilder _ body: () -> [StepStatement]
) -> AlgorithmElement where Name.RawValue == String {
    While(label, true, body)
}

/// Defines a labeled conditional loop.
///
/// Each execution of the body is one atomic transition. When `condition` is
/// false, control advances to the next labeled step.
public func While<Name: CaseIterable & RawRepresentable & Sendable>(
    _ label: Name,
    _ condition: some TypedExpression<Bool>,
    @DoBuilder _ body: () -> [StepStatement]
) -> AlgorithmElement where Name.RawValue == String {
    AlgorithmElement(model: .step(AlgorithmStepModel(
        label: AlgorithmLabelModel(name: label.rawValue),
        statements: body().map(\.model),
        loopCondition: condition.stateExpr
    )))
}

/// Enables the enclosing branch only when the condition holds.
public func Guard(_ condition: some TypedExpression<Bool>) -> StepStatement {
    StepStatement(model: .when(condition.stateExpr))
}

/// A PlusCal assertion. A false assertion creates a compiled safety
/// check at this atomic program-counter location.
public func Assert(_ condition: some TypedExpression<Bool>) -> StepStatement {
    StepStatement(model: .assert(condition.stateExpr))
}

/// Invokes a declared PlusCal procedure from a sequential algorithm step.
/// Arguments read the caller's values at the call, including earlier updates.
public func Call<Name: CaseIterable & RawRepresentable & Sendable>(
    _ target: Name,
    with arguments: (any StateExprConvertible)...
) -> StepStatement where Name.RawValue == String {
    StepStatement(model: .call(target: target.rawValue, arguments: arguments.map(\.stateExpr)))
}

/// Returns from the enclosing PlusCal procedure.
public func Return() -> StepStatement {
    StepStatement(model: .return)
}

public func Procedure<Name: CaseIterable & RawRepresentable & Sendable>(
    _ name: Name,
    @AlgorithmBuilder _ body: () -> [AlgorithmElement]
) -> AlgorithmElement where Name.RawValue == String {
    procedure(name: name.rawValue, parameters: [], components: body())
}

public func Procedure<Name: CaseIterable & RawRepresentable & Sendable, Value: TLAValueType>(
    _ name: Name,
    parameters: Value.Type,
    @AlgorithmBuilder _ body: (ProcedureParameter<Value>) -> [AlgorithmElement]
) -> AlgorithmElement where Name.RawValue == String {
    let parameterName = "parameter0"
    return procedure(
        name: name.rawValue,
        parameters: [.init(root: parameterName, initial: .value(Value.defaultValue.tlaValue), swiftTypeName: swiftSurfaceTypeName(for: Value.self))],
        components: body(ProcedureParameter(name: parameterName))
    )
}

public func Procedure<Name: CaseIterable & RawRepresentable & Sendable, Value: TLAValueType>(
    _ name: Name,
    parameters: Value.Type,
    @AlgorithmBuilder scoped body: (ProcedureParameter<Value>, ProcedureScope) -> [AlgorithmElement]
) -> AlgorithmElement where Name.RawValue == String {
    let parameterName = "parameter0"
    let scope = ProcedureScope()
    let body = body(ProcedureParameter(name: parameterName), scope)
    return procedure(
        name: name.rawValue,
        parameters: [.init(root: parameterName, initial: .value(Value.defaultValue.tlaValue), swiftTypeName: swiftSurfaceTypeName(for: Value.self))],
        components: scope.declarations + body
    )
}

private func procedure(
    name: String,
    parameters: [AlgorithmProcedureParameterModel],
    components: [AlgorithmElement]
) -> AlgorithmElement {
    let models = components.map(\.model)
    return AlgorithmElement(model: .procedure(.init(
        name: name,
        parameters: parameters,
        components: models
    )))
}

public func Procedure<Name: CaseIterable & RawRepresentable & Sendable, First: TLAValueType, Second: TLAValueType>(
    _ name: Name, parameters: First.Type, _ second: Second.Type,
    @AlgorithmBuilder _ body: (ProcedureParameter<First>, ProcedureParameter<Second>) -> [AlgorithmElement]
) -> AlgorithmElement where Name.RawValue == String {
    procedure(
        name: name.rawValue,
        parameters: [
            .init(root: "parameter0", initial: .value(First.defaultValue.tlaValue), swiftTypeName: swiftSurfaceTypeName(for: First.self)),
            .init(root: "parameter1", initial: .value(Second.defaultValue.tlaValue), swiftTypeName: swiftSurfaceTypeName(for: Second.self))
        ],
        components: body(.init(name: "parameter0"), .init(name: "parameter1"))
    )
}

public func Procedure<Name: CaseIterable & RawRepresentable & Sendable, A: TLAValueType, B: TLAValueType, C: TLAValueType>(
    _ name: Name, parameters: A.Type, _ b: B.Type, _ c: C.Type,
    @AlgorithmBuilder _ body: (ProcedureParameter<A>, ProcedureParameter<B>, ProcedureParameter<C>) -> [AlgorithmElement]
) -> AlgorithmElement where Name.RawValue == String {
    procedure(
        name: name.rawValue,
        parameters: [
            .init(root: "parameter0", initial: .value(A.defaultValue.tlaValue), swiftTypeName: swiftSurfaceTypeName(for: A.self)),
            .init(root: "parameter1", initial: .value(B.defaultValue.tlaValue), swiftTypeName: swiftSurfaceTypeName(for: B.self)),
            .init(root: "parameter2", initial: .value(C.defaultValue.tlaValue), swiftTypeName: swiftSurfaceTypeName(for: C.self))
        ],
        components: body(.init(name: "parameter0"), .init(name: "parameter1"), .init(name: "parameter2"))
    )
}

public func Procedure<Name: CaseIterable & RawRepresentable & Sendable, A: TLAValueType, B: TLAValueType, C: TLAValueType, D: TLAValueType>(
    _ name: Name, parameters: A.Type, _ b: B.Type, _ c: C.Type, _ d: D.Type,
    @AlgorithmBuilder _ body: (ProcedureParameter<A>, ProcedureParameter<B>, ProcedureParameter<C>, ProcedureParameter<D>) -> [AlgorithmElement]
) -> AlgorithmElement where Name.RawValue == String {
    procedure(
        name: name.rawValue,
        parameters: [
            .init(root: "parameter0", initial: .value(A.defaultValue.tlaValue), swiftTypeName: swiftSurfaceTypeName(for: A.self)),
            .init(root: "parameter1", initial: .value(B.defaultValue.tlaValue), swiftTypeName: swiftSurfaceTypeName(for: B.self)),
            .init(root: "parameter2", initial: .value(C.defaultValue.tlaValue), swiftTypeName: swiftSurfaceTypeName(for: C.self)),
            .init(root: "parameter3", initial: .value(D.defaultValue.tlaValue), swiftTypeName: swiftSurfaceTypeName(for: D.self))
        ],
        components: body(.init(name: "parameter0"), .init(name: "parameter1"), .init(name: "parameter2"), .init(name: "parameter3"))
    )
}

/// Binds a nondeterministically chosen member of a bounded formal set for one
/// atomic block. An empty set disables that block, as PlusCal `with (x \in S)`.
public func With<Domain: FormalSetValue>(
    _ source: some TypedExpression<Domain>,
    file: StaticString = #fileID,
    line: UInt = #line,
    column: UInt = #column,
    @DoBuilder _ body: (WithValue<Domain.Element>) -> [StepStatement]
) -> StepStatement {
    let variable = generatedBinderName(file: file, line: line, column: column)
    let value = WithValue<Domain.Element>(expression: .variable(variable))
    return StepStatement(model: .with(variable: variable, source: source.stateExpr, body(value).map(\.model)))
}

/// Binds two independent members for one atomic block.
///
/// This is the Swift spelling of PlusCal's `with (left \in Left; right \in Right)`.
/// It lowers to nested formal binders, so each choice remains independently
/// scoped and an empty source disables the whole block.
public func With<First: FormalSetValue, Second: FormalSetValue>(
    _ first: some TypedExpression<First>,
    _ second: some TypedExpression<Second>,
    file: StaticString = #fileID,
    line: UInt = #line,
    column: UInt = #column,
    @DoBuilder _ body: (WithValue<First.Element>, WithValue<Second.Element>) -> [StepStatement]
) -> StepStatement {
    With(first, file: file, line: line, column: column) { firstValue in
        With(second, file: file, line: line, column: column + 1) { secondValue in
            body(firstValue, secondValue)
        }
    }
}

/// Binds three independent members in formal left-to-right scope order.
public func With<First: FormalSetValue, Second: FormalSetValue, Third: FormalSetValue>(
    _ first: some TypedExpression<First>,
    _ second: some TypedExpression<Second>,
    _ third: some TypedExpression<Third>,
    file: StaticString = #fileID,
    line: UInt = #line,
    column: UInt = #column,
    @DoBuilder _ body: (WithValue<First.Element>, WithValue<Second.Element>, WithValue<Third.Element>) -> [StepStatement]
) -> StepStatement {
    With(first, file: file, line: line, column: column) { firstValue in
        With(second, file: file, line: line, column: column + 1) { secondValue in
            With(third, file: file, line: line, column: column + 2) { thirdValue in
                body(firstValue, secondValue, thirdValue)
            }
        }
    }
}

/// Binds four independent members in formal left-to-right scope order.
public func With<First: FormalSetValue, Second: FormalSetValue, Third: FormalSetValue, Fourth: FormalSetValue>(
    _ first: some TypedExpression<First>,
    _ second: some TypedExpression<Second>,
    _ third: some TypedExpression<Third>,
    _ fourth: some TypedExpression<Fourth>,
    file: StaticString = #fileID,
    line: UInt = #line,
    column: UInt = #column,
    @DoBuilder _ body: (WithValue<First.Element>, WithValue<Second.Element>, WithValue<Third.Element>, WithValue<Fourth.Element>) -> [StepStatement]
) -> StepStatement {
    With(first, second, third, file: file, line: line, column: column) { firstValue, secondValue, thirdValue in
        With(fourth, file: file, line: line, column: column + 3) { fourthValue in
            body(firstValue, secondValue, thirdValue, fourthValue)
        }
    }
}

/// Destructures a selected two-member formal tuple for one atomic block.
///
/// This is the typed Swift spelling of PlusCal's
/// `with <<first, second>> \in Pairs`. The generated bindings are formal
/// expressions.
public func With<Domain: FormalSetValue, First: TLAValueType, Second: TLAValueType>(
    _ pairs: some TypedExpression<Domain>,
    file: StaticString = #fileID,
    line: UInt = #line,
    column: UInt = #column,
    @DoBuilder _ body: (WithValue<First>, WithValue<Second>) -> [StepStatement]
) -> StepStatement where Domain.Element == Pair<First, Second> {
    With(pairs, file: file, line: line, column: column) { pair in
        Let(pair.first(), file: file, line: line, column: column + 1) { first in
            Let(pair.second(), file: file, line: line, column: column + 2) { second in
                body(first, second)
            }
        }
    }
}

/// Binds PlusCal's deterministic `with name = expression` form for one atomic
/// block. It lowers to a scoped TLA+ `LET name == expression IN ...`
/// expression.
public func Let<Value: TLAValueType>(
    _ value: some TypedExpression<Value>,
    file: StaticString = #fileID,
    line: UInt = #line,
    column: UInt = #column,
    @DoBuilder _ body: (WithValue<Value>) -> [StepStatement]
) -> StepStatement {
    let variable = generatedBinderName(file: file, line: line, column: column)
    let bound = WithValue<Value>(expression: .variable(variable))
    return StepStatement(model: .letBinding(variable: variable, value: value.stateExpr, body(bound).map(\.model)))
}

public func Let<Value: TLAValueType>(
    _ value: Value,
    file: StaticString = #fileID,
    line: UInt = #line,
    column: UInt = #column,
    @DoBuilder _ body: (WithValue<Value>) -> [StepStatement]
) -> StepStatement {
    Let(Expr(value), file: file, line: line, column: column) { body($0) }
}

/// Tests whether a bounded formal set has a member that satisfies `predicate`.
///
/// This is the typed Swift spelling of TLA+ `\\E value \\in domain : predicate`.
public func Exists<Domain: FormalSetValue, Predicate: TypedExpression<Bool>>(
    in domain: some TypedExpression<Domain>,
    file: StaticString = #fileID,
    line: UInt = #line,
    column: UInt = #column,
    where predicate: (WithValue<Domain.Element>) -> Predicate
) -> Expr<Bool> {
    let variable = generatedBinderName(file: file, line: line, column: column)
    return Expr(.exists(domain.stateExpr, variable, predicate(WithValue(expression: .variable(variable))).stateExpr))
}

/// Tests a predicate for two independently bound members.
///
/// This is the Swift spelling of nested TLA+ existential quantifiers. The
/// nested AST preserves the same scope and short-circuit semantics as the
/// source language's multi-binder form.
public func Exists<First: FormalSetValue, Second: FormalSetValue, Predicate: TypedExpression<Bool>>(
    in first: some TypedExpression<First>,
    and second: some TypedExpression<Second>,
    file: StaticString = #fileID,
    line: UInt = #line,
    column: UInt = #column,
    where predicate: (WithValue<First.Element>, WithValue<Second.Element>) -> Predicate
) -> Expr<Bool> {
    Exists(in: first, file: file, line: line, column: column) { firstValue in
        Exists(in: second, file: file, line: line, column: column + 1) { secondValue in
            predicate(firstValue, secondValue)
        }
    }
}

/// Tests whether every bounded formal set member satisfies `predicate`.
///
/// This is the typed Swift spelling of TLA+ `\\A value \\in domain : predicate`.
public func ForAll<Domain: FormalSetValue, Predicate: TypedExpression<Bool>>(
    in domain: some TypedExpression<Domain>,
    file: StaticString = #fileID,
    line: UInt = #line,
    column: UInt = #column,
    where predicate: (WithValue<Domain.Element>) -> Predicate
) -> Expr<Bool> {
    let variable = generatedBinderName(file: file, line: line, column: column)
    return Expr(.forAll(domain.stateExpr, variable, predicate(WithValue(expression: .variable(variable))).stateExpr))
}

/// Tests a predicate for every pair of independently bound members.
public func ForAll<First: FormalSetValue, Second: FormalSetValue, Predicate: TypedExpression<Bool>>(
    in first: some TypedExpression<First>,
    and second: some TypedExpression<Second>,
    file: StaticString = #fileID,
    line: UInt = #line,
    column: UInt = #column,
    where predicate: (WithValue<First.Element>, WithValue<Second.Element>) -> Predicate
) -> Expr<Bool> {
    ForAll(in: first, file: file, line: line, column: column) { firstValue in
        ForAll(in: second, file: file, line: line, column: column + 1) { secondValue in
            predicate(firstValue, secondValue)
        }
    }
}

/// Tests a predicate for every member of a declared finite domain.
///
/// This is the typed Swift spelling of a bounded TLA+ `\\A value \\in Type`
/// predicate. It is useful for properties over a PlusCal process family.
public func ForAll<Value: FiniteTLAValueDomain, Predicate: TypedExpression<Bool>>(
    _ domain: FiniteDomain<Value>,
    file: StaticString = #fileID,
    line: UInt = #line,
    column: UInt = #column,
    where predicate: (WithValue<Value>) -> Predicate
) -> Expr<Bool> {
    let variable = generatedBinderName(file: file, line: line, column: column)
    return Expr(.forAll(
        .setLiteral(domain.values.map { .value($0.tlaValue) }),
        variable,
        predicate(WithValue(expression: .variable(variable))).stateExpr
    ))
}

/// True when a process in the surrounding `Algorithm` has reached `Done`.
/// The program counter remains lowerer-owned; this avoids raw string-keyed
/// inspection of generated control state.
public func Finished() -> Expr<Bool> {
    Expr(.equal(.programCounter, .controlLocation(.done)))
}

/// True when one member of a process family has reached `Done`.
/// The program counter remains lowerer-owned; this avoids raw string-keyed
/// inspection of generated control state.
public func Finished<Value: TLAValueType>(_ process: some TypedExpression<Value>) -> Expr<Bool> {
    Expr(.equal(
        .functionApply(.programCounter, process.stateExpr),
        .controlLocation(.done)
    ))
}

/// True when one process is at a named PlusCal label.
///
/// This is the typed way to state properties about algorithm control flow.
/// The generated program counter remains an implementation detail.
public func At<Label: CaseIterable & RawRepresentable & Sendable, Value: TLAValueType>(
    _ label: Label,
    _ process: some TypedExpression<Value>
) -> Expr<Bool> where Label.RawValue == String {
    Expr(.equal(
        .functionApply(.programCounter, process.stateExpr),
        .controlLocation(.init(label.rawValue))
    ))
}

extension TypedExpression {
    /// True when the process is at any of the named algorithm steps.
    public func isAt<Label: CaseIterable & RawRepresentable & Sendable>(
        anyOf first: Label, _ rest: Label...
    ) -> Expr<Bool> where Label.RawValue == String {
        rest.reduce(At(first, self)) { $0 || At($1, self) }
    }
}

/// A writable model location with a statically known value type.
public protocol AssignmentTarget<Value>: TypedExpression where ExpressionValue == Value {
    associatedtype Value: TLAValueType
    var algorithmLValue: AlgorithmLValue<Value> { get }
}

extension AlgorithmLValue: AssignmentTarget {
    public var algorithmLValue: Self { self }
}
extension Var: AssignmentTarget {}
extension SharedVariable: AssignmentTarget {}
extension LocalVariable: AssignmentTarget {}
extension MacroParameter: AssignmentTarget {}

extension AssignmentTarget {
    /// Writes the new value when the modeled step executes.
    public func set(_ value: Value) -> StepStatement { Assign(self, to: value) }

    public func set<Element: NoneEncodedOptionalElement & TLAValueType>(_ expression: some TypedExpression<Element>) -> StepStatement where Value == Element? {
        Assign(self, to: Expr<Value>(.assertView(expression.stateExpr, Element.presentValueShape)))
    }

    public func set(_ expression: some TypedExpression<Value>) -> StepStatement {
        Assign(self, to: expression)
    }

    public subscript(
        _ index: Value.Key
    ) -> AlgorithmLValue<Value.Value> where Value: FormalDictionaryValue {
        self[index.expr]
    }

    public subscript(
        _ index: some TypedExpression<Value.Key>
    ) -> AlgorithmLValue<Value.Value> where Value: FormalDictionaryValue {
        let base = algorithmLValue
        return AlgorithmLValue(model: .function(base: base.model, key: index.stateExpr), sourceIssue: base.sourceIssue)
    }

    public subscript<Domain: FiniteTLAValueDomain, Range: TLAValueType>(_ index: Domain) -> AlgorithmLValue<Range>
    where Value == Function<Domain, Range> {
        let base = algorithmLValue
        return AlgorithmLValue(model: .function(base: base.model, key: finiteDomainIndex(index)), sourceIssue: base.sourceIssue)
    }

    public subscript<Domain: FiniteTLAValueDomain, Range: TLAValueType>(_ index: some TypedExpression<Domain>) -> AlgorithmLValue<Range>
    where Value == Function<Domain, Range> {
        let base = algorithmLValue
        return AlgorithmLValue(model: .function(base: base.model, key: index.stateExpr), sourceIssue: base.sourceIssue)
    }
}

extension AssignmentTarget where Value: FormalSequenceValue {
    /// The element at a one-based index, as a location a step can write.
    ///
    /// A write to an index outside `1...count` fails the same way a read does. It never leaves the sequence unchanged.
    public subscript(_ index: some TypedExpression<Int>) -> AlgorithmLValue<Value.Element> {
        let base = algorithmLValue
        return AlgorithmLValue(model: .element(base: base.model, index: index.stateExpr), sourceIssue: base.sourceIssue)
    }

    /// Exchanges the elements at two one-based indices in one step. Both indices must be in `1...count`.
    public func swapAt(_ first: some TypedExpression<Int>, _ second: some TypedExpression<Int>) -> StepStatement {
        set(Expr<Value>(.tupleSwapping(stateExpr, first.stateExpr, second.stateExpr)))
    }

    public func append(_ element: some TypedExpression<Value.Element>) -> StepStatement {
        set(appending(element))
    }

    public func append(_ element: Value.Element) -> StepStatement { append(element.expr) }
}

extension AssignmentTarget where Value: FormalSetValue {
    public func insert(_ member: some TypedExpression<Value.Element>) -> StepStatement {
        set(inserting(member))
    }

    public func insert(_ member: Value.Element) -> StepStatement { insert(member.expr) }

    public func remove(_ member: some TypedExpression<Value.Element>) -> StepStatement {
        set(removing(member))
    }

    public func remove(_ member: Value.Element) -> StepStatement { remove(member.expr) }

    public func formUnion<Other: FormalSetValue>(_ other: some TypedExpression<Other>) -> StepStatement
    where Other.Element == Value.Element {
        set(union(other))
    }
}

extension AssignmentTarget where Value: FormalDictionaryValue {
    /// Maps `key` to `value`, adding the key if it is absent.
    public func updateValue(
        _ value: some TypedExpression<Value.Value>, forKey key: some TypedExpression<Value.Key>
    ) -> StepStatement {
        set(updatingValue(value, forKey: key))
    }

    /// Removes `key`. An absent key leaves the dictionary unchanged.
    public func removeValue(forKey key: some TypedExpression<Value.Key>) -> StepStatement {
        set(removingValue(forKey: key))
    }

    public func updateValue(_ value: Value.Value, forKey key: some TypedExpression<Value.Key>) -> StepStatement {
        set(updatingValue(value, forKey: key))
    }

    public func updateValue(_ value: some TypedExpression<Value.Value>, forKey key: Value.Key) -> StepStatement {
        set(updatingValue(value, forKey: key))
    }

    public func updateValue(_ value: Value.Value, forKey key: Value.Key) -> StepStatement {
        set(updatingValue(value, forKey: key))
    }

    public func removeValue(forKey key: Value.Key) -> StepStatement { set(removingValue(forKey: key)) }
}

extension AssignmentTarget where Value: _GeneratedRecordValue {
    public subscript<Field: TLAValueType>(dynamicMember keyPath: KeyPath<Value, Field>) -> AlgorithmLValue<Field> {
        let base = algorithmLValue
        guard let name = Value._formalRecordFieldName(keyPath) else {
            return AlgorithmLValue(model: base.model, sourceIssue: .recordField(type: String(reflecting: Value.self)))
        }
        return AlgorithmLValue(model: .field(base.model, name), sourceIssue: base.sourceIssue)
    }
}

public func Assign<Target: AssignmentTarget, Expression: TypedExpression>(
    _ target: Target,
    to value: Expression
) -> StepStatement where Target.Value == Expression.ExpressionValue {
    let location = target.algorithmLValue
    guard location.sourceIssue == nil else { return StepStatement(model: .rejected(.invalidTarget)) }
    return StepStatement(model: .set(target: location.model, value: value.stateExpr))
}

public func Assign<Target: AssignmentTarget>(_ target: Target, to value: Target.Value) -> StepStatement {
    Assign(target, to: value.expr)
}

/// Adds to an integer location when the modeled step executes.
public func += (target: some AssignmentTarget<Int>, amount: some TypedExpression<Int>) -> StepStatement {
    let location = target.algorithmLValue
    return Assign(location, to: location + amount)
}

/// Ordered alternatives. Only the first true condition executes.
public struct ConditionalStep: Sendable {
    fileprivate var arms: [(StateExpr, [AlgorithmStatementModel])]

    public func ElseIf(_ condition: some TypedExpression<Bool>, @DoBuilder _ body: () -> [StepStatement]) -> Self {
        var next = self
        next.arms.append((condition.stateExpr, body().map(\.model)))
        return next
    }

    public func ElseIf(_ condition: some TypedExpression<Bool>, @DoBuilder _ body: () -> [StepStatement],
                       @DoBuilder else fallback: () -> [StepStatement]) -> StepStatement {
        ElseIf(condition, body).ending(with: fallback())
    }

    fileprivate func ending(with fallback: [StepStatement]) -> StepStatement {
        StepStatement(model: AlgorithmStatementModel.conditional(arms, otherwise: fallback.map(\.model)))
    }
}

public func If(_ condition: some TypedExpression<Bool>, @DoBuilder _ then: () -> [StepStatement]) -> ConditionalStep {
    ConditionalStep(arms: [(condition.stateExpr, then().map(\.model))])
}

// Keep explicitly StepStatement-typed callers while inferring the chainable form inside Do.
@_disfavoredOverload
public func If(
    _ condition: some TypedExpression<Bool>,
    @DoBuilder _ then: () -> [StepStatement],
    @DoBuilder else otherwise: @escaping () -> [StepStatement] = { [] }
) -> StepStatement {
    StepStatement(model: .ifElse(condition.stateExpr, then().map(\.model), otherwise().map(\.model)))
}

/// Builds a typed formal conditional value.
///
/// This is distinct from the statement-builder `If(condition) { ... } else: { ... }` form.
public func If<Then: TypedExpression, Otherwise: TypedExpression>(
    _ condition: some TypedExpression<Bool>,
    then: Then,
    else otherwise: Otherwise
) -> Expr<Then.ExpressionValue> where Then.ExpressionValue == Otherwise.ExpressionValue {
    Expr(.ifThenElse(condition.stateExpr, then.stateExpr, otherwise.stateExpr))
}

public func If<Value: TLAValueType>(
    _ condition: some TypedExpression<Bool>, then: Value, else otherwise: Value
) -> Expr<Value> {
    If(condition, then: then.expr, else: otherwise.expr)
}

public func If<Expression: TypedExpression>(
    _ condition: some TypedExpression<Bool>, then: Expression.ExpressionValue, else otherwise: Expression
) -> Expr<Expression.ExpressionValue> {
    If(condition, then: then.expr, else: otherwise)
}

public func If<Expression: TypedExpression>(
    _ condition: some TypedExpression<Bool>, then: Expression, else otherwise: Expression.ExpressionValue
) -> Expr<Expression.ExpressionValue> {
    If(condition, then: then, else: otherwise.expr)
}

public struct GuardedAlternative: Sendable {
    fileprivate let statements: [AlgorithmStatementModel]
}

@resultBuilder
public enum GuardedChoiceBuilder {
    public static func buildBlock(
        _ first: GuardedAlternative, _ second: GuardedAlternative, _ remaining: GuardedAlternative...
    ) -> StepStatement {
        StepStatement(model: .guardedChoice(first.statements, second.statements, remaining: remaining.map(\.statements)))
    }
}

/// Every enabled alternative contributes successors, in declaration order.
public func Either(@GuardedChoiceBuilder _ alternatives: () -> StepStatement) -> StepStatement {
    alternatives()
}

/// Guards run from left to right before the branch's first update.
public func When(
    _ condition: some TypedExpression<Bool>, _ rest: any TypedExpression<Bool>...,
    @DoBuilder then body: () -> [StepStatement]
) -> GuardedAlternative {
    let guards: [AlgorithmStatementModel] = [.when(condition.stateExpr)] + rest.map { .when($0.stateExpr) }
    return GuardedAlternative(statements: guards + body().map(\.model))
}

public func Either(
    @DoBuilder _ first: () -> [StepStatement],
    @DoBuilder or second: @escaping () -> [StepStatement]
) -> StepStatement {
    StepStatement(model: .either(first().map(\.model), second().map(\.model)))
}

public func Choose<Value: FiniteTLAValueDomain>(
    _ domain: FiniteDomain<Value>,
    file: StaticString = #fileID,
    line: UInt = #line,
    column: UInt = #column,
    @DoBuilder _ body: (ProcessIdentifier<Value>) -> [StepStatement]
) -> StepStatement {
    let name = generatedBinderName(file: file, line: line, column: column)
    let value = ProcessIdentifier<Value>(expression: .variable(name))
    return StepStatement(model: .choose(variable: name, domain: domain.stateExpr, body(value).map(\.model)))
}

/// Binds an ordered pair of values from finite domains. This lowers to nested
/// PlusCal choices, so the second binder is scoped inside the first.
public func Choose<First: FiniteTLAValueDomain, Second: FiniteTLAValueDomain>(
    _ firstDomain: FiniteDomain<First>,
    _ secondDomain: FiniteDomain<Second>,
    file: StaticString = #fileID,
    line: UInt = #line,
    column: UInt = #column,
    @DoBuilder _ body: (ProcessIdentifier<First>, ProcessIdentifier<Second>) -> [StepStatement]
) -> StepStatement {
    let firstName = generatedBinderName(file: file, line: line, column: column)
    let secondName = generatedBinderName(file: file, line: line, column: column + 1)
    let first = ProcessIdentifier<First>(expression: .variable(firstName))
    let second = ProcessIdentifier<Second>(expression: .variable(secondName))
    return StepStatement(model: .choose(
        variable: firstName,
        domain: firstDomain.stateExpr,
        [.choose(variable: secondName, domain: secondDomain.stateExpr, body(first, second).map(\.model))]
    ))
}

/// Binds one integer from an explicit, finite range for an atomic block.
///
/// This is the natural bounded spelling of PlusCal `with (value \in Nat)`
/// when a TLC configuration supplies the finite range. The range defines the
/// formal choice branches explored by the runtime.
public func Choose(
    _ domain: ClosedRange<Int>,
    file: StaticString = #fileID,
    line: UInt = #line,
    column: UInt = #column,
    @DoBuilder _ body: (WithValue<Int>) -> [StepStatement]
) -> StepStatement {
    let name = generatedBinderName(file: file, line: line, column: column)
    let value = WithValue<Int>(expression: .variable(name))
    return StepStatement(model: .choose(
        variable: name,
        domain: .integerRange(.int(domain.lowerBound), .int(domain.upperBound)),
        body(value).map(\.model)
    ))
}

/// Binds an ordered pair of integers from explicit finite ranges.
public func Choose(
    _ firstDomain: ClosedRange<Int>,
    _ secondDomain: ClosedRange<Int>,
    file: StaticString = #fileID,
    line: UInt = #line,
    column: UInt = #column,
    @DoBuilder _ body: (WithValue<Int>, WithValue<Int>) -> [StepStatement]
) -> StepStatement {
    let firstName = generatedBinderName(file: file, line: line, column: column)
    let secondName = generatedBinderName(file: file, line: line, column: column + 1)
    let first = WithValue<Int>(expression: .variable(firstName))
    let second = WithValue<Int>(expression: .variable(secondName))
    return StepStatement(model: .choose(
        variable: firstName,
        domain: .integerRange(.int(firstDomain.lowerBound), .int(firstDomain.upperBound)),
        [.choose(variable: secondName, domain: .integerRange(.int(secondDomain.lowerBound), .int(secondDomain.upperBound)), body(first, second).map(\.model))]
    ))
}

public func Goto<Label: CaseIterable & RawRepresentable & Sendable>(_ label: Label) -> StepStatement where Label.RawValue == String {
    StepStatement(model: .goto(AlgorithmLabelModel(name: label.rawValue)))
}

public func Stop() -> StepStatement {
    StepStatement(model: .stop)
}

/// A PlusCal no-op. It changes no user state but still advances control.
public func Skip() -> StepStatement {
    StepStatement(model: .skip)
}

extension AlgorithmStatementModel {
    /// A macro body as PlusCal allows it (manual 3.5): without while, call, return or goto.
    /// `Stop` is `goto Done`. A body that breaks the rule expands to a rejection at each use.
    package static func plusCalMacroBody(_ statements: [Self]) -> [Self] {
        AlgorithmValidator.containsControlTransfer(statements) ? [.rejected(.plusCalMacroControlTransfer)] : statements
    }
}

package enum AlgorithmValidator {
    package static func validate(_ model: AlgorithmModel) -> [AlgorithmDiagnostic] {
        var diagnostics: [AlgorithmDiagnostic] = []
        if model.name.hasPrefix("__pcal_") {
            diagnostics.append(AlgorithmDiagnostic(.reservedName, at: .algorithm))
        } else if isFormalIdentifier(model.name) == false {
            diagnostics.append(AlgorithmDiagnostic(.invalidName, at: .algorithm))
        }
        let procedureNames = model.procedures.map(\.name)
        let procedures = Set(procedureNames)
        let procedureArities = model.procedures.reduce(into: [String: Int]()) {
            $0[$1.name] = $1.parameters.count
        }
        if procedures.count < procedureNames.count {
            diagnostics.append(.init(.duplicateProcedure, at: .algorithm))
        }
        let procedureVariables = model.procedures.flatMap { procedure in
            procedure.parameters.map(\.root) + procedure.locals.map(\.root)
        }
        if Set(procedureVariables).count < procedureVariables.count {
            diagnostics.append(.init(.duplicateProcedureVariable, at: .algorithm))
        }
        // A call of P, and a return from P, set P's parameters and locals.
        let variablesOfProcedure = Dictionary(model.procedures.map { procedure in
            (procedure.name, Set(procedure.parameters.map(\.root) + procedure.locals.map(\.root)))
        }, uniquingKeysWith: { $0.union($1) })

        if !model.processes.isEmpty, !model.sequentialSteps.isEmpty {
            diagnostics.append(AlgorithmDiagnostic(.invalidAlgorithmComponent, at: .algorithm))
        }
        if model.sequentialFairness == .weak,
           (!model.processes.isEmpty || model.sequentialSteps.isEmpty) {
            diagnostics.append(AlgorithmDiagnostic(.invalidSequentialFairness, at: .algorithm))
        }
        let sequentialLabels = model.sequentialSteps.map(\.label.name)
        if Set(sequentialLabels).count != sequentialLabels.count {
            diagnostics.append(AlgorithmDiagnostic(.duplicateLabel, at: .algorithm))
        }
        let processNames = model.processes.compactMap(\.name)
        if Set(processNames).count != processNames.count {
            diagnostics.append(AlgorithmDiagnostic(.duplicateLabel, at: .algorithm))
        }

        for (index, component) in model.components.enumerated() {
            switch component {
            case .shared(let state):
                validateName(state.root, at: .algorithm, diagnostics: &diagnostics)
            case .process(let process):
                validate(
                    process,
                    index: index,
                    procedures: procedures,
                    procedureArities: procedureArities,
                    procedureVariables: variablesOfProcedure,
                    diagnostics: &diagnostics
                )
            case .procedure(let procedure):
                validate(
                    procedure,
                    index: index,
                    procedures: procedures,
                    procedureArities: procedureArities,
                    procedureVariables: variablesOfProcedure,
                    diagnostics: &diagnostics
                )
            case .invariant(let invariant), .reachable(let invariant):
                validateName(invariant.name, at: .algorithm, diagnostics: &diagnostics)
            case .temporal(let temporal):
                validateName(temporal.name, at: .algorithm, diagnostics: &diagnostics)
            case .invalidPlacement:
                break
            case .formalOperator(let definition):
                validateName(definition.name, at: .algorithm, diagnostics: &diagnostics)
            case .stateConstraint, .actionConstraint:
                break
            case .step(let step):
                validateSequential(
                    step,
                    labels: Set(model.sequentialSteps.map(\.label.name)),
                    procedures: procedures,
                    procedureArities: procedureArities,
                    procedureVariables: variablesOfProcedure,
                    diagnostics: &diagnostics
                )
            case .local:
                diagnostics.append(AlgorithmDiagnostic(.invalidAlgorithmComponent, at: .algorithm))
            }
        }
        return diagnostics
    }

    private static func validateSequential(
        _ step: AlgorithmStepModel,
        labels: Set<String>,
        procedures: Set<String>,
        procedureArities: [String: Int],
        procedureVariables: [String: Set<String>],
        diagnostics: inout [AlgorithmDiagnostic]
    ) {
        let allSteps = labels
        validateName(step.label.name, at: .algorithm, diagnostics: &diagnostics)
        if controlTransferCounts(step.statements).contains(where: { $0 > 1 }) {
            diagnostics.append(AlgorithmDiagnostic(.invalidAtomicControlFlow, at: .algorithm))
        }
        diagnostics += plusCalStepRules(step.statements, procedureVariables: procedureVariables, returning: [])
            .map { AlgorithmDiagnostic($0, at: .algorithm) }
        validateStatements(
            step.statements,
            at: .algorithm,
            labels: allSteps,
            procedures: procedures,
            procedureArities: procedureArities,
            inProcedure: false,
            diagnostics: &diagnostics
        )
    }

    private static func validate(
        _ process: AlgorithmProcessModel,
        index: Int,
        procedures: Set<String>,
        procedureArities: [String: Int],
        procedureVariables: [String: Set<String>],
        diagnostics: inout [AlgorithmDiagnostic]
    ) {
        let processAnchor = AlgorithmDiagnosticAnchor.process(index)
        if let name = process.name {
            validateName(name, at: processAnchor, diagnostics: &diagnostics)
        }
        if let id = process.population.fixedID {
            switch id {
            case .value, .parameter: break
            default: diagnostics.append(.init(.invalidFixedProcessID, at: processAnchor))
            }
        }
        if let members = process.domain.literalSetMembers {
            validateDomain(members, at: processAnchor, diagnostics: &diagnostics)
        } else if case .sourceIssue(.finiteDomain(_, let problem)) = process.domain {
            diagnostics.append(.init(problem == .empty ? .emptyDomain : .duplicateDomainMember, at: processAnchor))
        }

        let steps = process.steps
        let labels = steps.map(\.label.name)
        for label in labels {
            validateName(label, at: processAnchor, diagnostics: &diagnostics)
        }
        if Set(labels).count != labels.count {
            diagnostics.append(AlgorithmDiagnostic(.duplicateLabel, at: processAnchor))
        }

        let exemptions = process.fairnessExcludedLabels.map(\.name)
        if Set(exemptions).count != exemptions.count {
            diagnostics.append(.init(.duplicateFairnessExemption, at: processAnchor))
        }
        for label in exemptions where !labels.contains(label) || process.fairness == .none {
            diagnostics.append(.init(.invalidFairnessExemption, at: .step(process: index, label: label)))
        }

        for component in process.components {
            switch component {
            case .local(let state):
                validateName(state.root, at: processAnchor, diagnostics: &diagnostics)
            case .step(let step):
                validate(
                    step,
                    process: index,
                    labels: Set(labels),
                    procedures: procedures,
                    procedureArities: procedureArities,
                    procedureVariables: procedureVariables,
                    diagnostics: &diagnostics
                )
            case .invariant(let invariant), .reachable(let invariant):
                validateName(invariant.name, at: processAnchor, diagnostics: &diagnostics)
            case .temporal(let temporal):
                validateName(temporal.name, at: processAnchor, diagnostics: &diagnostics)
            case .invalidPlacement:
                continue
            case .stateConstraint, .actionConstraint:
                continue
            case .formalOperator:
                diagnostics.append(AlgorithmDiagnostic(.invalidAlgorithmComponent, at: processAnchor))
            case .shared, .process, .procedure:
                diagnostics.append(AlgorithmDiagnostic(.invalidAlgorithmComponent, at: processAnchor))
            }
        }

    }

    private static func validate(
        _ step: AlgorithmStepModel,
        process: Int,
        labels: Set<String>,
        procedures: Set<String>,
        procedureArities: [String: Int],
        procedureVariables: [String: Set<String>],
        diagnostics: inout [AlgorithmDiagnostic]
    ) {
        let anchor = AlgorithmDiagnosticAnchor.step(process: process, label: step.label.name)
        if controlTransferCounts(step.statements).contains(where: { $0 > 1 }) {
            diagnostics.append(AlgorithmDiagnostic(.invalidAtomicControlFlow, at: anchor))
        }
        diagnostics += plusCalStepRules(step.statements, procedureVariables: procedureVariables, returning: [])
            .map { AlgorithmDiagnostic($0, at: anchor) }
        validateStatements(
            step.statements,
            at: anchor,
            labels: labels,
            procedures: procedures,
            procedureArities: procedureArities,
            inProcedure: false,
            diagnostics: &diagnostics
        )
    }

    private static func validate(
        _ procedure: AlgorithmProcedureModel,
        index: Int,
        procedures: Set<String>,
        procedureArities: [String: Int],
        procedureVariables: [String: Set<String>],
        diagnostics: inout [AlgorithmDiagnostic]
    ) {
        let anchor = AlgorithmDiagnosticAnchor.process(index)
        validateName(procedure.name, at: anchor, diagnostics: &diagnostics)
        let labels = procedure.steps.map(\.label.name)
        if labels.isEmpty || Set(labels).count < labels.count {
            diagnostics.append(.init(.duplicateLabel, at: anchor))
        }
        procedure.parameters.forEach {
            validateName($0.root, at: anchor, diagnostics: &diagnostics)
        }
        procedure.locals.forEach {
            validateName($0.root, at: anchor, diagnostics: &diagnostics)
        }
        if procedure.locals.contains(where: { if case .memberOf = $0.initialization { true } else { false } }) {
            diagnostics.append(.init(.plusCalProcedureLocalChoice, at: anchor))
        }
        for step in procedure.steps {
            let stepAnchor = AlgorithmDiagnosticAnchor.step(process: index, label: step.label.name)
            validateName(step.label.name, at: stepAnchor, diagnostics: &diagnostics)
            if controlTransferCounts(step.statements).contains(where: { $0 > 1 }) {
                diagnostics.append(.init(.invalidAtomicControlFlow, at: stepAnchor))
            }
            diagnostics += plusCalStepRules(step.statements, procedureVariables: procedureVariables,
                returning: procedureVariables[procedure.name] ?? []).map { AlgorithmDiagnostic($0, at: stepAnchor) }
            validateStatements(
                step.statements,
                at: stepAnchor,
                labels: Set(labels),
                procedures: procedures,
                procedureArities: procedureArities,
                inProcedure: true,
                diagnostics: &diagnostics
            )
        }
        for component in procedure.components {
            switch component {
            case .local, .step, .invalidPlacement:
                break
            case .shared, .process, .procedure, .invariant, .reachable, .temporal,
                 .formalOperator, .stateConstraint, .actionConstraint:
                diagnostics.append(.init(.invalidAlgorithmComponent, at: anchor))
            }
        }
    }

    private static func validateStatements(
        _ statements: [AlgorithmStatementModel],
        at anchor: AlgorithmDiagnosticAnchor,
        labels: Set<String>,
        procedures: Set<String>,
        procedureArities: [String: Int],
        inProcedure: Bool,
        diagnostics: inout [AlgorithmDiagnostic]
    ) {
        for (index, statement) in statements.enumerated() {
            switch statement {
            case .rejected(let code):
                diagnostics.append(AlgorithmDiagnostic(code, at: anchor))
            case .when, .assert, .skip:
                break
            case .letBinding(_, _, let body), .with(_, _, let body):
                validateStatements(body, at: anchor, labels: labels, procedures: procedures, procedureArities: procedureArities, inProcedure: inProcedure, diagnostics: &diagnostics)
            case .set(let target, _):
                validateName(target.root, at: anchor, diagnostics: &diagnostics)
            case .parallel(let assignments):
                assignments.forEach { validateName($0.target.root, at: anchor, diagnostics: &diagnostics) }
            case .ifElse(_, let then, let otherwise), .either(let then, let otherwise):
                validateStatements(then, at: anchor, labels: labels, procedures: procedures, procedureArities: procedureArities, inProcedure: inProcedure, diagnostics: &diagnostics)
                validateStatements(otherwise, at: anchor, labels: labels, procedures: procedures, procedureArities: procedureArities, inProcedure: inProcedure, diagnostics: &diagnostics)
            case .choose(_, let domain, let body):
                if case .setLiteral(let members) = domain {
                    if members.isEmpty {
                        diagnostics.append(.init(.emptyDomain, at: anchor))
                    } else if Set(members).count != members.count {
                        diagnostics.append(.init(.duplicateDomainMember, at: anchor))
                    }
                }
                validateStatements(body, at: anchor, labels: labels, procedures: procedures, procedureArities: procedureArities, inProcedure: inProcedure, diagnostics: &diagnostics)
            case .goto(let label):
                if index < statements.index(before: statements.endIndex) {
                    diagnostics.append(.init(.invalidAtomicControlFlow, at: anchor))
                }
                if !labels.contains(label.name) {
                    diagnostics.append(AlgorithmDiagnostic(.invalidTarget, at: anchor))
                }
            case .call(let target, let arguments):
                if procedures.contains(target) == false {
                    diagnostics.append(.init(.invalidProcedureTarget, at: anchor))
                }
                if let expected = procedureArities[target],
                   expected < arguments.count || expected > arguments.count {
                    diagnostics.append(.init(.invalidProcedureArity, at: anchor))
                }
                let followedByReturn: Bool
                if statements.indices.contains(index + 1), case .return = statements[index + 1] {
                    followedByReturn = true
                } else {
                    followedByReturn = false
                }
                if index < statements.index(before: statements.endIndex), followedByReturn == false {
                    diagnostics.append(.init(.invalidProcedureControlFlow, at: anchor))
                }
            case .return:
                if inProcedure == false {
                    diagnostics.append(.init(.invalidProcedureReturn, at: anchor))
                }
                if index < statements.index(before: statements.endIndex) {
                    diagnostics.append(.init(.invalidProcedureControlFlow, at: anchor))
                }
            case .stop:
                if index < statements.index(before: statements.endIndex) {
                    diagnostics.append(.init(.invalidAtomicControlFlow, at: anchor))
                }
            }
        }
    }

    /// The PlusCal labeling rules (manual 3.7) that apply inside one step, which is one PlusCal label.
    /// `returning` holds the variables that a `return` in this step sets: the enclosing procedure's.
    static func plusCalStepRules(
        _ statements: [AlgorithmStatementModel], procedureVariables: [String: Set<String>], returning: Set<String>
    ) -> [AlgorithmDiagnosticCode] {
        var codes: [AlgorithmDiagnosticCode] = []
        var repeated = false
        _ = assignedPaths(statements, from: [[]], procedureVariables: procedureVariables, returning: returning,
            repeated: &repeated)
        if repeated { codes.append(.plusCalRepeatedAssignment) }
        if followsNestedTransfer(statements) { codes.append(.plusCalStatementAfterTransfer) }
        return codes
    }

    /// The sets of variables assigned along each control path. A repeated root sets `repeated`.
    private static func assignedPaths(
        _ statements: [AlgorithmStatementModel], from start: Set<Set<String>>,
        procedureVariables: [String: Set<String>], returning: Set<String>, repeated: inout Bool
    ) -> Set<Set<String>> {
        var paths = start
        func assign(_ roots: Set<String>) {
            paths = Set(paths.map { path in
                if !path.isDisjoint(with: roots) { repeated = true }
                return path.union(roots)
            })
        }
        func nested(_ body: [AlgorithmStatementModel], from start: Set<Set<String>>) -> Set<Set<String>> {
            assignedPaths(body, from: start, procedureVariables: procedureVariables, returning: returning,
                repeated: &repeated)
        }
        var index = statements.startIndex
        while index < statements.endIndex {
            switch statements[index] {
            case .set(let target, _):
                assign([target.root])
            case .parallel(let assignments):
                // One multiple assignment may set several components of one variable.
                assign(Set(assignments.map(\.target.root)))
            case .call(let target, _):
                assign(procedureVariables[target] ?? [])
                // `call P; return` performs both returns in one step (manual 3.4).
                if statements.indices.contains(index + 1), case .return = statements[index + 1] { index += 1 }
            case .return:
                assign(returning)
            case .letBinding(_, _, let body), .with(_, _, let body), .choose(_, _, let body):
                paths = nested(body, from: paths)
            case .ifElse(_, let first, let second), .either(let first, let second):
                paths = nested(first, from: paths).union(nested(second, from: paths))
            case .rejected, .when, .assert, .goto, .stop, .skip:
                break
            }
            index += 1
        }
        return paths
    }

    /// Whether a statement follows, in one sequence, a compound statement that contains a goto, call,
    /// return or stop. PlusCal requires a label there; a step has none.
    private static func followsNestedTransfer(_ statements: [AlgorithmStatementModel]) -> Bool {
        for (index, statement) in statements.enumerated() {
            let bodies: [[AlgorithmStatementModel]]
            switch statement {
            case .letBinding(_, _, let body), .with(_, _, let body), .choose(_, _, let body): bodies = [body]
            case .ifElse(_, let first, let second), .either(let first, let second): bodies = [first, second]
            default: continue
            }
            if bodies.contains(where: followsNestedTransfer) { return true }
            if index < statements.index(before: statements.endIndex), bodies.contains(where: containsControlTransfer) {
                return true
            }
        }
        return false
    }

    static func containsControlTransfer(_ statements: [AlgorithmStatementModel]) -> Bool {
        statements.contains { statement in
            switch statement {
            case .goto, .call, .return, .stop: true
            case .letBinding(_, _, let body), .with(_, _, let body), .choose(_, _, let body):
                containsControlTransfer(body)
            case .ifElse(_, let first, let second), .either(let first, let second):
                containsControlTransfer(first) || containsControlTransfer(second)
            case .rejected, .when, .assert, .set, .parallel, .skip: false
            }
        }
    }

    static func controlTransferCounts(_ statements: [AlgorithmStatementModel]) -> [Int] {
        var paths = [0]
        var index = statements.startIndex
        while index < statements.endIndex {
            let statement = statements[index]
            let statementPaths: [Int]
            if case .call = statement,
               statements.indices.contains(index + 1),
               case .return = statements[index + 1] {
                statementPaths = [1]
                index += 2
            } else {
                switch statement {
                case .goto, .call, .return, .stop:
                    statementPaths = [1]
                case .letBinding(_, _, let body), .with(_, _, let body), .choose(_, _, let body):
                    statementPaths = controlTransferCounts(body)
                case .parallel:
                    statementPaths = [0]
                case .ifElse(_, let then, let otherwise), .either(let then, let otherwise):
                    statementPaths = controlTransferCounts(then) + controlTransferCounts(otherwise)
                case .rejected, .when, .assert, .set, .skip:
                    statementPaths = [0]
                }
                index += 1
            }
            paths = paths.flatMap { path in statementPaths.map { path + $0 } }
        }
        return paths
    }

    private static func validateDomain(
        _ domain: [TLAValue],
        at anchor: AlgorithmDiagnosticAnchor,
        diagnostics: inout [AlgorithmDiagnostic]
    ) {
        if domain.isEmpty {
            diagnostics.append(AlgorithmDiagnostic(.emptyDomain, at: anchor))
        } else if Set(domain).count != domain.count {
            diagnostics.append(AlgorithmDiagnostic(.duplicateDomainMember, at: anchor))
        }
    }

    private static func validateName(
        _ name: String,
        at anchor: AlgorithmDiagnosticAnchor,
        diagnostics: inout [AlgorithmDiagnostic]
    ) {
        if name.hasPrefix("__pcal_") {
            diagnostics.append(AlgorithmDiagnostic(.reservedName, at: anchor))
        } else if isPlusCalDeclarationName(name) == false {
            diagnostics.append(AlgorithmDiagnostic(.invalidName, at: anchor))
        }
    }
}

extension DoBuilder {
    public static func buildExpression(_ call: TransitionEffectCall) -> [StepStatement] {
        [StepStatement(model: call.append)]
    }
}
