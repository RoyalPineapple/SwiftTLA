import SwiftTLA
package struct CompiledRecordEntry: Hashable, Sendable {
    package let name: String
    package let value: IRExpr
}

package struct CompiledCaseBranch: Hashable, Sendable {
    package let condition: IRExpr
    package let value: IRExpr
}

/// An ordered, nonempty CASE. Each test owns its selected value; OTHER belongs to no arm.
package struct CompiledCase: Hashable, Sendable {
    enum OperandRole: Hashable { case condition(Int), value(Int), otherwise }

    // Keep one complete arm through every rewrite. OTHER alone cannot supply the final condition and value.
    // [Compiler invariants](../README.md#ordered-selection)
    private let first: CompiledCaseBranch
    private let remaining: [CompiledCaseBranch]
    package let otherwise: IRExpr?

    init(first: CompiledCaseBranch, remaining: [CompiledCaseBranch], otherwise: IRExpr?) {
        self.first = first
        self.remaining = remaining
        self.otherwise = otherwise
    }

    var branchCount: Int { remaining.count + 1 }
    var lastBranch: CompiledCaseBranch { remaining.last ?? first }

    func branch(at index: Int) -> CompiledCaseBranch {
        index == 0 ? first : remaining[index - 1]
    }

    func forEachBranch(_ visit: (CompiledCaseBranch) throws -> Void) rethrows {
        try visit(first)
        try remaining.forEach(visit)
    }

    func operand(at role: OperandRole) -> IRExpr? {
        switch role {
        case .condition(let index): branch(at: index).condition
        case .value(let index): branch(at: index).value
        case .otherwise: otherwise
        }
    }

    func successor(of role: OperandRole) -> OperandRole? {
        switch role {
        case .condition(let index): .value(index)
        case .value(let index) where index + 1 < branchCount: .condition(index + 1)
        case .value: otherwise == nil ? nil : .otherwise
        case .otherwise: nil
        }
    }

    func forEachOperand(reversed: Bool = false, _ visit: (OperandRole, IRExpr) throws -> Void) rethrows {
        if reversed, let otherwise { try visit(.otherwise, otherwise) }
        for offset in 0..<branchCount {
            let index = reversed ? branchCount - 1 - offset : offset
            let arm = branch(at: index)
            if reversed {
                try visit(.value(index), arm.value)
                try visit(.condition(index), arm.condition)
            } else {
                try visit(.condition(index), arm.condition)
                try visit(.value(index), arm.value)
            }
        }
        if !reversed, let otherwise { try visit(.otherwise, otherwise) }
    }

    func mapOperands(_ transform: (OperandRole, IRExpr) throws -> IRExpr) rethrows -> Self {
        func rewrite(_ index: Int, _ arm: CompiledCaseBranch) throws -> CompiledCaseBranch {
            try .init(condition: transform(.condition(index), arm.condition), value: transform(.value(index), arm.value))
        }
        return try .init(first: rewrite(0, first),
            remaining: remaining.enumerated().map { try rewrite($0.offset + 1, $0.element) },
            otherwise: otherwise.map { try transform(.otherwise, $0) })
    }
}

/// A sequence fold binds its member and accumulator only in the combination body.
package struct CompiledFold: Hashable, Sendable {
    enum OperandRole: Hashable { case body, initial, sequence }

    let member: BinderID
    let accumulator: BinderID
    let direction: SequenceFoldDirection
    let body: IRExpr
    let initial: IRExpr
    let sequence: IRExpr

    func forEachOperand(reversed: Bool, _ visit: (OperandRole, IRExpr) throws -> Void) rethrows {
        if reversed {
            try visit(.sequence, sequence)
            try visit(.initial, initial)
            try visit(.body, body)
        } else {
            try visit(.body, body)
            try visit(.initial, initial)
            try visit(.sequence, sequence)
        }
    }

    func mapOperands(_ transform: (OperandRole, IRExpr) throws -> IRExpr) rethrows -> Self {
        try .init(member: member, accumulator: accumulator, direction: direction,
            body: transform(.body, body), initial: transform(.initial, initial), sequence: transform(.sequence, sequence))
    }
}

private struct CompiledDependencyScope {
    var operatorBindings: [OperatorID: CompiledDependencyBinding<CompiledFormalOperator>] = [:]
    var valueBindings: [BinderID: CompiledDependencyBinding<IRExpr>] = [:]
}

private final class CompiledDependencyBinding<Value> {
    let value: Value
    let scope: CompiledDependencyScope

    init(_ value: Value, scope: CompiledDependencyScope) {
        self.value = value
        self.scope = scope
    }
}

private struct CompiledPendingDependencyCall {
    let arguments: [CompiledFormalCallArgument]
    let scope: CompiledDependencyScope
    var processedValues: Set<BinderID> = []
    var processedOperatorDemands = 0
}

private struct CompiledOperatorParameterDemand {
    let identity: Int
    let parameter: OperatorID
    let arguments: [CompiledFormalCallArgument]
    let scope: CompiledDependencyScope
}

private struct CompiledOperatorDemandKey: Hashable {
    let identity: Int
    let parameter: OperatorID
}

struct CompiledStateRequirements: Sendable {
    var variables: Set<VariableID> = []
    var enabledActions: Set<ActionID> = []
    var requiresCompleteState: Bool { !enabledActions.isEmpty }
}

extension IRExpr {
    /// Diagnostic-only reflection of the outer case, without rendering its payload.
    package var diagnosticName: String {
        operation.diagnosticName
    }

    func stateRequirements(operators: CompiledOperators) -> CompiledStateRequirements {
        var variables: Set<VariableID> = []
        var enabledActions: Set<ActionID> = []
        var activeOperators: Set<OperatorID> = []
        var activeValues: Set<BinderID> = []
        var demandedValues: [OperatorID: Set<BinderID>] = [:]
        var operatorDemands: [OperatorID: [CompiledOperatorParameterDemand]] = [:]
        var pendingCalls: [OperatorID: [CompiledPendingDependencyCall]] = [:]
        var operatorsApplyingDemands: Set<OperatorID> = []
        var operatorDemandKeys: Set<CompiledOperatorDemandKey> = []
        var nextOperatorDemandIdentity = 0
        var work: [() -> Void] = []

        func bind(
            _ parameters: [CompiledFormalParameter],
            to arguments: [CompiledFormalCallArgument],
            in scope: CompiledDependencyScope,
            from argumentScope: CompiledDependencyScope
        ) -> CompiledDependencyScope {
            var nested = scope
            for (parameter, argument) in zip(parameters, arguments) {
                switch (parameter, argument) {
                case (.value(let binder, _), .value(let expression)):
                    nested.valueBindings[binder] = .init(expression, scope: argumentScope)
                case (.operator(let id, _), .operator(let supplied)):
                    nested.operatorBindings[id] = .init(supplied, scope: argumentScope)
                default:
                    break
                }
            }
            return nested
        }

        func visitCall(
            _ operation: CompiledFormalOperator,
            arguments: [CompiledFormalCallArgument],
            scope: CompiledDependencyScope
        ) {
            visitCall(.init(operation, scope: scope), arguments: arguments, argumentScope: scope)
        }

        func visitCall(
            _ operation: CompiledDependencyBinding<CompiledFormalOperator>,
            arguments: [CompiledFormalCallArgument],
            argumentScope: CompiledDependencyScope
        ) {
            work.append { processCall(operation, arguments: arguments, argumentScope: argumentScope) }
        }

        func processCall(
            _ operation: CompiledDependencyBinding<CompiledFormalOperator>,
            arguments: [CompiledFormalCallArgument],
            argumentScope: CompiledDependencyScope
        ) {
            switch operation.value {
            case .lambda(let id, _):
                guard let lambda = operators[id] else { return }
                visit(
                    lambda.body,
                    scope: bind(lambda.parameters, to: arguments, in: operation.scope, from: argumentScope)
                )
            case .reference(let id, _):
                if let supplied = operation.scope.operatorBindings[id] {
                    if let owner = operators.operatorParameterOwners[id], operatorsApplyingDemands.contains(owner) == false {
                        let identity = nextOperatorDemandIdentity
                        nextOperatorDemandIdentity += 1
                        operatorDemandKeys.insert(.init(identity: identity, parameter: id))
                        operatorDemands[owner, default: []].append(.init(
                            identity: identity,
                            parameter: id,
                            arguments: arguments,
                            scope: operation.scope
                        ))
                    }
                    visitCall(supplied, arguments: arguments, argumentScope: operation.scope)
                    return
                }
                guard activeOperators.insert(id).inserted else {
                    // Swift helpers evaluate every value argument before entering the body. The active body already
                    // supplies its own dependencies, so a recursive call only adds its argument dependencies. Sending
                    // these eager calls through pending parameter demand can repeatedly enqueue a nested recursive
                    // helper when it appears as another helper's argument, without learning any new demand.
                    if let declaration = operators[id], declaration.evaluatesArgumentsEagerly,
                       declaration.parameters.allSatisfy({ if case .value = $0 { true } else { false } }) {
                        for argument in arguments {
                            if case .value(let value) = argument { visit(value, scope: argumentScope) }
                        }
                    } else {
                        pendingCalls[id, default: []].append(.init(arguments: arguments, scope: operation.scope))
                    }
                    return
                }
                demandedValues[id] = []
                operatorDemands[id] = []
                pendingCalls[id] = []
                work.append {
                    activeOperators.remove(id)
                    demandedValues.removeValue(forKey: id)
                    operatorDemands.removeValue(forKey: id)
                    pendingCalls.removeValue(forKey: id)
                }
                work.append { visitPendingCalls(for: id) }
                if let declaration = operators[id] {
                    let nested = bind(declaration.parameters, to: arguments, in: operation.scope, from: argumentScope)
                    visit(declaration.body, scope: nested)
                    if declaration.evaluatesArgumentsEagerly {
                        for (parameter, argument) in zip(declaration.parameters, arguments) {
                            if case .value(let binder, _) = parameter, case .value(let value) = argument {
                                demandedValues[id, default: []].insert(binder)
                                visit(value, scope: argumentScope)
                            }
                        }
                    }
                    if let domain = declaration.domain {
                        visit(domain, scope: nested)
                        if case .value(let parameter, _) = declaration.parameters.first {
                            demandedValues[id, default: []].insert(parameter)
                        }
                        if case .value(let argument) = arguments.first {
                            visit(argument, scope: argumentScope)
                        }
                    }
                    return
                }
            }
        }

        func visitPendingCalls(for operation: OperatorID) {
            guard let parameters = operators[operation]?.parameters else { return }

            func resolve(
                _ operation: CompiledFormalOperator,
                in scope: CompiledDependencyScope
            ) -> CompiledDependencyBinding<CompiledFormalOperator>? {
                var resolved = CompiledDependencyBinding(operation, scope: scope)
                var visited: Set<OperatorID> = []
                while case .reference(let id, _) = resolved.value {
                    guard let supplied = resolved.scope.operatorBindings[id] else { break }
                    guard visited.insert(id).inserted else { return nil }
                    resolved = supplied
                }
                return resolved
            }

            var calls = pendingCalls[operation, default: []]
            var valueWork: [(IRExpr, CompiledDependencyScope)] = []
            var operatorWork: [(CompiledDependencyBinding<CompiledFormalOperator>, [CompiledFormalCallArgument], CompiledDependencyScope)] = []
            for index in calls.indices {
                for (parameter, argument) in zip(parameters, calls[index].arguments) {
                    switch (parameter, argument) {
                    case (.value(let binder, _), .value(let expression))
                        where demandedValues[operation, default: []].contains(binder)
                            && calls[index].processedValues.insert(binder).inserted:
                        valueWork.append((expression, calls[index].scope))
                    default:
                        break
                    }
                }
                let demands = operatorDemands[operation, default: []]
                while calls[index].processedOperatorDemands < demands.count {
                    let demand = demands[calls[index].processedOperatorDemands]
                    calls[index].processedOperatorDemands += 1
                    var supplied: CompiledFormalOperator?
                    for (parameter, argument) in zip(parameters, calls[index].arguments) {
                        guard case .operator(let id, _) = parameter,
                              id == demand.parameter,
                              case .operator(let argument) = argument
                        else { continue }
                        supplied = argument
                        break
                    }
                    guard let supplied else { continue }
                    if case .reference(let parameter, _) = supplied,
                       operators.operatorParameterOwners[parameter] == operation,
                       operatorDemandKeys.insert(.init(
                           identity: demand.identity,
                           parameter: parameter
                       )).inserted {
                        operatorDemands[operation, default: []].append(.init(
                            identity: demand.identity,
                            parameter: parameter,
                            arguments: demand.arguments,
                            scope: demand.scope
                        ))
                    }
                    guard let supplied = resolve(supplied, in: calls[index].scope)
                    else { continue }
                    let argumentScope = bind(
                        parameters,
                        to: calls[index].arguments,
                        in: demand.scope,
                        from: calls[index].scope
                    )
                    operatorWork.append((supplied, demand.arguments, argumentScope))
                }
            }
            pendingCalls[operation] = calls
            guard valueWork.isEmpty == false || operatorWork.isEmpty == false else {
                pendingCalls.removeValue(forKey: operation)
                return
            }
            work.append { visitPendingCalls(for: operation) }
            for call in operatorWork.reversed() {
                work.append { operatorsApplyingDemands.remove(operation) }
                visitCall(call.0, arguments: call.1, argumentScope: call.2)
                work.append { operatorsApplyingDemands.insert(operation) }
            }
            valueWork.reversed().forEach { visit($0.0, scope: $0.1) }
        }

        func visit(_ expression: IRExpr, scope: CompiledDependencyScope) {
            work.append { process(expression, scope: scope) }
        }

        func process(_ expression: IRExpr, scope: CompiledDependencyScope) {
            switch expression.operation {
            case .value, .controlLocation:
                return
            case .boundValue(let binder):
                if let owner = operators.valueParameterOwners[binder], operatorsApplyingDemands.contains(owner) == false {
                    demandedValues[owner, default: []].insert(binder)
                }
                guard let binding = scope.valueBindings[binder], activeValues.insert(binder).inserted
                else { return }
                work.append { activeValues.remove(binder) }
                visit(binding.value, scope: binding.scope)
            case .enabledAction(let action):
                enabledActions.insert(action)
                for argument in expression.children { visit(argument, scope: scope) }
            case .stateVariable(let variable):
                variables.insert(variable)
            case .operatorReference(let id):
                visitCall(.reference(id, arity: 0), arguments: [], scope: scope)
            case .functionApply where expression.children[0].referencedOperator != nil:
                let id = expression.children[0].referencedOperator!
                let argument = expression.children[1]
                visitCall(.reference(id, arity: 1), arguments: [.value(argument)], scope: scope)
            case .operatorApplication(let operation, let arguments):
                visitCall(operation, arguments: arguments, scope: scope)
            case .letValue(let binder, let eager):
                let value = expression.children[0]
                let body = expression.children[1]

                var nested = scope
                nested.valueBindings[binder] = .init(value, scope: scope)
                visit(body, scope: nested)
                if eager { visit(value, scope: scope) }

            default:
                expression.forEachStructuralOperand { _, child in visit(child, scope: scope) }
            }
        }

        visit(self, scope: .init())
        while let next = work.popLast() { next() }
        return .init(variables: variables, enabledActions: enabledActions)
    }
}

/// An operator reference; bodies and captures belong to the declaration table.
package enum CompiledFormalOperator: Hashable, Sendable {
    case lambda(OperatorID, arity: Int)
    case reference(OperatorID, arity: Int)

    package var declarationID: OperatorID {
        switch self {
        case .lambda(let id, _), .reference(let id, _): id
        }
    }

    package var arity: Int {
        switch self {
        case .lambda(_, let arity), .reference(_, let arity): return arity
        }
    }
}

package enum CompiledFormalCallArgument: Hashable, Sendable {
    case value(IRExpr)
    case `operator`(CompiledFormalOperator)
}

/// A named or anonymous operator with one owned body and capture declaration.
package struct CompiledOperatorDefinition: Sendable {
    package let id: OperatorID
    package let parameters: [CompiledFormalParameter]
    package let domain: IRExpr?
    package let body: IRExpr
    package let isRecursive: Bool
    /// Lexically enclosing values read by this declaration, including nested bodies.
    package let capturedBindings: Set<BinderID>
    /// Every value bound around this declaration. No call can make it capture any other value.
    package let enclosingBindings: Set<BinderID>
    /// Calls can also depend on the captures of other local declarations.
    package let referencedOperators: Set<OperatorID>
    var declaredResultType: CompiledValueType?
    var evaluatesArgumentsEagerly = false
}

/// The lexical result of a scheduled evaluation and, for a write, its resolved destination.
package enum IRDefinition: Sendable {
    case local(BinderID)
    case write(BinderID, target: VariableID, failureArm: Int?)

    /// A shared prefix has no selected arm. An unconditional action uses arm zero.
    package var failureArm: Int? {
        if case .write(_, _, let arm) = self { return arm }
        return nil
    }

    package var binder: BinderID {
        switch self {
        case .local(let binder), .write(let binder, _, _): return binder
        }
    }

    package var target: VariableID? {
        if case .write(_, let target, _) = self { return target }
        return nil
    }
}

/// The shared transition structure over compiled expressions.
package indirect enum IRAction: Sendable {
    /// A complete checked process turn. Its authored method produces the whole successor.
    case authoredTurn(AuthoredTurn)
    case assign(VariableID, IRExpr)
    case unchanged(VariableID)
    case guard_(IRExpr)
    case existsAction(BinderID, IRExpr, Self)
    case ifElse(IRExpr, Self, Self)
    case define(IRDefinition, IRExpr, Self)
    case and(Self, Self)
    case or(Self, Self)

    package func map(_ transform: (IRExpr) throws -> IRExpr) rethrows -> IRAction {
        try traverse(scope: .init(), mode: .rewrite, observe: { _, _ in }) { expression, _, _ in
            try transform(expression)
        }
    }
}

extension IRAction {
    func verifyBranchwiseContinuation(at path: String) throws {
        if case .authoredTurn = self { return }
        var pending: [(IRAction, Bool)] = [(self, false)]
        while let (node, withinConjunctionLeft) = pending.popLast() {
            switch node {
            case .authoredTurn:
                throw CompilationDiagnostic(
                    code: .invalidFormalDeclaration, stage: .lowering, path: path,
                    expected: "an authored turn as the entire action body",
                    actual: "an authored turn nested inside another action expression",
                    nextSafeAction: "Report this action-lowering defect."
                )
            case .assign, .unchanged, .guard_:
                break
            case .define(_, _, let body):
                pending.append((body, withinConjunctionLeft))
            case .ifElse(_, let yes, let no):
                pending.append((no, withinConjunctionLeft))
                pending.append((yes, withinConjunctionLeft))
            case .and(let left, let right):
                pending.append((right, withinConjunctionLeft))
                pending.append((left, true))
            case .or(let left, let right):
                guard !withinConjunctionLeft else { throw nonBranchwiseContinuation(at: path) }
                pending.append((right, false))
                pending.append((left, false))
            case .existsAction(_, _, let body):
                guard !withinConjunctionLeft else { throw nonBranchwiseContinuation(at: path) }
                pending.append((body, false))
            }
        }
    }

    private func nonBranchwiseContinuation(at path: String) -> CompilationDiagnostic {
        CompilationDiagnostic(
            code: .invalidFormalDeclaration, stage: .lowering, path: path,
            expected: "a compiled action with each alternative's continuation inside its branch",
            actual: "a conjunction may pass multiple left-hand candidates to a fallible continuation",
            nextSafeAction: "Report this action-lowering defect; no generated output is safe to use."
        )
    }
}

package struct CompiledActionBinding: Sendable {
    package let binder: BinderID
    package let sourceName: String
    package let domain: IRExpr
    package let generatedSwiftType: String?

    package func map(_ transform: (IRExpr) throws -> IRExpr) rethrows -> Self {
        .init(binder: binder, sourceName: sourceName, domain: try transform(domain),
            generatedSwiftType: generatedSwiftType)
    }

    package var literalMembers: [CompiledValue]? {
        domain.literalSetMembers
    }
}

extension IRExpr {
    package var literalSetMembers: [CompiledValue]? {
        guard case .setLiteral = operation else { return nil }
        let members = children.compactMap { child -> CompiledValue? in
            guard case .value(let value) = child.operation else { return nil }
            return value
        }
        return members.count == children.count ? members : nil
    }
}

/// A state expression and the action enabledness it requires, analyzed once.
package struct CompiledStateQuery: Sendable {
    package let expression: IRExpr
    package let enabledActions: Set<ActionID>
    package init(expression: IRExpr, enabledActions: Set<ActionID>) {
        self.expression = expression
        self.enabledActions = enabledActions
    }

    package func map(
        _ transform: (IRExpr) throws -> IRExpr
    ) rethrows -> CompiledStateQuery {
        .init(expression: try transform(expression), enabledActions: enabledActions)
    }
}

extension PredicateBody where Expression == CompiledStateQuery {
    var loweredQuery: CompiledStateQuery? {
        guard case .expression(let query) = self else { return nil }
        return query
    }

    /// Count alone cannot detect swapped getters, roles or reordered clauses.
    func matches(swift: String, formal: String? = nil) -> Bool {
        guard case .getter(let name, let key, _) = self else { return true }
        return swift == name && (formal == nil || formal == key)
    }
}

/// Keep clauses in source order. The compiler can diagnose each clause without
/// first joining the expressions and later taking the conjunction apart.
package struct CompiledClause: Sendable {
    package let sourceOffset: Int?
    package let body: PredicateBody<CompiledStateQuery>
    package var loweredQuery: CompiledStateQuery? { body.loweredQuery }

    package func map(_ transform: (IRExpr) throws -> IRExpr) rethrows -> CompiledClause {
        .init(sourceOffset: sourceOffset, body: try body.mapExpression { try $0.map(transform) })
    }
}

package struct CompiledStatePredicate: Sendable {
    package let id: PropertyID
    package let name: String
    /// Only assertions and expressions unresolved in this macro invocation need IR.
    package let body: PredicateBody<CompiledStateQuery>
    package var loweredQuery: CompiledStateQuery? { body.loweredQuery }

    package func map(
        _ transform: (IRExpr) throws -> IRExpr
    ) rethrows -> CompiledStatePredicate {
        .init(id: id, name: name, body: try body.mapExpression { try $0.map(transform) })
    }
}

package struct CompiledTemporal<Expression: Sendable>: Sendable {
    package let id: PropertyID
    package let name: String
    package let expression: TemporalCondition<Expression>
    package let bindings: [CompiledActionBinding]

    package init(id: PropertyID, name: String, expression: TemporalCondition<Expression>, bindings: [CompiledActionBinding] = []) {
        self.id = id
        self.name = name
        self.expression = expression
        self.bindings = bindings
    }

    package func map<Result: Sendable>(
        _ transform: (Expression) throws -> Result
    ) rethrows -> CompiledTemporal<Result> {
        .init(id: id, name: name, expression: try expression.map(transform), bindings: bindings)
    }
}

package struct CompiledActionCall: Hashable, Sendable {
    package let action: ActionID
    package let arguments: [CompiledValue]
}

package struct CompiledFairnessCondition: Sendable {
    package enum Scope: Hashable, Sendable {
        case next
        case action(ActionID)
        case actionGroup([ActionID])
        case actionCall(CompiledActionCall)
        case eachAction(ActionID)
        case eachActionGroup(CompiledProcessFairnessGroup)
    }

    package let scope: Scope
    package let isStrong: Bool
    package let projection: IRExpr?
    package let preserved: IRExpr?
    package let enabledActions: Set<ActionID>

    package init(scope: Scope, isStrong: Bool, projection: IRExpr? = nil,
                 preserved: IRExpr? = nil, enabledActions: Set<ActionID> = []) {
        self.scope = scope
        self.isStrong = isStrong
        self.projection = projection
        self.preserved = preserved
        self.enabledActions = enabledActions
    }

    package func map(_ transform: (IRExpr) throws -> IRExpr) rethrows -> Self {
        try .init(scope: scope, isStrong: isStrong, projection: projection.map(transform),
                  preserved: preserved.map(transform), enabledActions: enabledActions)
    }
}

package enum CompiledFormalParameter: Hashable, Sendable {
    case value(BinderID, typeName: String? = nil)
    case `operator`(OperatorID, arity: Int)

    var valueBinder: BinderID? {
        if case .value(let binder, _) = self { return binder }
        return nil
    }
}

package enum CompiledVariableInitialization: Sendable {
    case value(IRExpr)
    case memberOf(IRExpr)

    package func map(
        _ transform: (IRExpr) throws -> IRExpr
    ) rethrows -> CompiledVariableInitialization {
        switch self {
        case .value(let expression): .value(try transform(expression))
        case .memberOf(let expression): .memberOf(try transform(expression))
        }
    }
}

struct CompiledFormalModuleReplacement: Sendable {
    let moduleName: String
    let operatorName: String
    let definitionName: String
    let expression: IRExpr
}

struct CompiledModuleArgument: Sendable {
    let parameter: String
    let value: IRExpr
}

struct CompiledModuleInstance: Sendable {
    let id: ModuleInstanceID
    let arguments: [CompiledModuleArgument]
}

/// Transitive lexical requirements, independent of a particular checking scope.
struct CompiledOperatorDependencies: Equatable, Sendable {
    let bindings: Set<BinderID>
    let operators: Set<OperatorID>
}

/// Declaration order and parameter ownership recorded during lowering.
package struct CompiledOperators: Sendable {
    private(set) var definitions: [OperatorID: CompiledOperatorDefinition] = [:]
    private(set) var dependencies: [OperatorID: CompiledOperatorDependencies] = [:]

    subscript(id: OperatorID) -> CompiledOperatorDefinition? { definitions[id] }

    package var formalDefinitionIDs: [OperatorID] = []
    package var recursiveFunctionIDs: [OperatorID] = []
    private(set) var valueParameterOwners: [BinderID: OperatorID] = [:]
    private(set) var operatorParameterOwners: [OperatorID: OperatorID] = [:]

    mutating func register(_ definition: CompiledOperatorDefinition) {
        definitions[definition.id] = definition
        for parameter in definition.parameters {
            switch parameter {
            case .value(let binder, _): valueParameterOwners[binder] = definition.id
            case .operator(let id, _): operatorParameterOwners[id] = definition.id
            }
        }
    }

    /// Run after all module, algorithm, and refinement declarations have been lowered.
    mutating func resolveDependencies() {
        var dependencies = definitions.mapValues {
            CompiledOperatorDependencies(bindings: $0.capturedBindings, operators: $0.referencedOperators)
        }
        var callers: [OperatorID: Set<OperatorID>] = [:]
        for declaration in definitions.values {
            for dependency in declaration.referencedOperators where definitions[dependency] != nil {
                callers[dependency, default: []].insert(declaration.id)
            }
        }
        var pending = Set(definitions.keys)
        while let dependency = pending.popFirst() {
            guard let required = dependencies[dependency] else { continue }
            for caller in callers[dependency, default: []] {
                guard let previous = dependencies[caller] else { continue }
                let combined = CompiledOperatorDependencies(
                    bindings: previous.bindings.union(required.bindings),
                    operators: previous.operators.union(required.operators))
                if combined != previous {
                    dependencies[caller] = combined
                    pending.insert(caller)
                }
            }
        }
        // An operator that it calls can need a value bound elsewhere, such as inside a recursive caller.
        for (id, definition) in definitions {
            guard let required = dependencies[id] else { continue }
            dependencies[id] = .init(bindings: required.bindings.intersection(definition.enclosingBindings),
                operators: required.operators)
        }
        self.dependencies = dependencies
    }
}

package struct CompiledSemantics: Sendable {
    package var behavior: CompiledBehavior
    package var operators: CompiledOperators
    let formalModuleReplacements: [CompiledFormalModuleReplacement]
    let moduleInstances: [CompiledModuleInstance]
}
