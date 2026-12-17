import Foundation
import SwiftTLA

/// A compile-time function instance. No specialization metadata enters a machine.
package struct CheckedOperatorSpecialization: Hashable, Sendable {
    package let operation: CompiledFormalOperator
    package let arguments: [CompiledValueType]
    package let resultContext: CompiledValueType
    package let captures: [BinderID: CompiledValueType]
    package let callbacks: [OperatorID: CheckedCallbackIdentity]
}

package struct CheckedCallbackIdentity: Hashable, Sendable {
    package let operation: CompiledFormalOperator
    package let captures: [BinderID: CompiledValueType]
    package let callbacks: [OperatorID: CheckedCallbackIdentity]
    fileprivate func strictlyContains(_ other: CheckedCallbackIdentity) -> Bool {
        self != other && callbacks.values.contains { $0 == other || $0.strictlyContains(other) }
    }

}

private struct CheckedCallbackBinding: Sendable {
    let operation: CompiledFormalOperator
    let scope: TypeChecker
    let forwardedFrom: OperatorID?
    let identity: CheckedCallbackIdentity

    init(operation: CompiledFormalOperator, scope: TypeChecker) {
        self.operation = operation
        self.scope = scope
        forwardedFrom = nil
        let captures = scope.captures(of: operation)
        identity = .init(operation: operation, captures: captures.bindings, callbacks: captures.callbacks)
    }

    init(forwarding binding: CheckedCallbackBinding, from origin: OperatorID) {
        operation = binding.operation
        scope = binding.scope
        forwardedFrom = origin
        identity = binding.identity
    }
}

private struct ArgumentSource: Sendable {
    let expression: IRExpr
    let scope: TypeChecker
}

/// A checked call argument retains its type and lexical source together.
private enum CheckedCallArgument: Sendable {
    case value(type: CompiledValueType, domain: Set<CompiledValue>?, source: ArgumentSource)
    case `operator`(CheckedCallbackBinding)
}

private struct ArgumentRefinement: Hashable, Sendable {
    let expression: IRExpr
    let bindings: [BinderID: CompiledValueType]
    let expected: CompiledValueType
}

package enum CheckedOperatorImplementation: Sendable {
    case checked(body: IRExpr, domainGuard: IRExpr?)
    case recursive
}

package final class CheckedOperatorCall: Hashable, Sendable {
    package static func == (lhs: CheckedOperatorCall, rhs: CheckedOperatorCall) -> Bool { lhs === rhs }
    package func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }

    package let specialization: CheckedOperatorSpecialization
    package let parameters: [(binder: BinderID, type: CompiledValueType)]
    package let implementation: CheckedOperatorImplementation
    package let result: CompiledValueType
    package let callbackArguments: [OperatorID: CompiledFormalOperator]

    fileprivate init(specialization: CheckedOperatorSpecialization,
         parameters: [(binder: BinderID, type: CompiledValueType)],
         implementation: CheckedOperatorImplementation, result: CompiledValueType,
         callbackArguments: [OperatorID: CompiledFormalOperator]) {
        self.parameters = parameters
        self.specialization = .init(operation: specialization.operation,
            arguments: parameters.map(\.type), resultContext: result,
            captures: specialization.captures, callbacks: specialization.callbacks)
        self.implementation = implementation
        self.result = result
        self.callbackArguments = callbackArguments
    }
}

/// Lexical scopes are needed to finish checking callers, never by the checked program.
private struct CheckedCallResult: Sendable {
    let call: CheckedOperatorCall
    let refinedBindings: [BinderID: CompiledValueType]
    let boundOperators: [OperatorID: CheckedCallbackBinding]
    let callbackUses: [OperatorID: [CheckedCallResult]]

    init(specialization: CheckedOperatorSpecialization, parameters: [BinderID],
         implementation: CheckedOperatorImplementation, result: CompiledValueType,
         bindings: [BinderID: CompiledValueType], boundOperators: [OperatorID: CheckedCallbackBinding],
         callbackUses: [OperatorID: [CheckedCallResult]],
         callbackArguments: [OperatorID: CompiledFormalOperator]) {
        call = .init(specialization: specialization,
            parameters: parameters.map { (binder: $0, type: bindings[$0] ?? .unknown) },
            implementation: implementation, result: result,
            callbackArguments: callbackArguments)
        refinedBindings = bindings
        self.boundOperators = boundOperators
        self.callbackUses = callbackUses
    }
}

/// Checking retains the representation before an implicit use-site conversion.
struct CheckedType: Sendable {
    let type: CompiledValueType
    let computationType: CompiledValueType
    /// Expected types for pending operands; completed children own their result types.
    let operandContexts: [CompiledValueType]
    let call: CheckedOperatorCall?
    var children: [IRExpr] = []

    init(type: CompiledValueType, computationType: CompiledValueType, operandContexts: [CompiledValueType] = [], call: CheckedOperatorCall? = nil, children: [IRExpr] = []) {
        self.type = type
        self.computationType = computationType
        self.operandContexts = operandContexts
        self.call = call
        self.children = children
    }
}

private struct OperatorBodyCheck {
    let specialization: CheckedOperatorSpecialization
    let parameters: [BinderID]
    var inputTypes: [BinderID: CompiledValueType]
    let body: IRExpr
    let domain: IRExpr?
    var context: CompiledValueType
    let callbackArguments: [OperatorID: CompiledFormalOperator]
}

private enum OperatorCheck {
    case recursive(CheckedCallResult)
    case body(OperatorBodyCheck)
}

private struct PendingCallCheck {
    let expression: IRExpr
    let operation: CompiledFormalOperator
    let arguments: [CompiledFormalCallArgument]
    let checkedArguments: [CheckedCallArgument]
    let callbackID: OperatorID?
    let expected: CompiledValueType
}

private enum BoundValueCheck {
    case checked(CheckedType)
    case argument(ArgumentSource, ArgumentRefinement)
    case domain(IRExpr)
}

private struct SavedValueBinding {
    let id: BinderID
    let type: CompiledValueType?
    let source: IRExpr?
    let domain: Set<CompiledValue>?
}

private enum SequenceBodyCheck {
    case selection(member: BinderID, sequence: IRExpr, predicate: IRExpr)
    case fold(CompiledFold)

    var member: BinderID {
        switch self {
        case .selection(let member, _, _): member
        case .fold(let fold): fold.member
        }
    }

    var sequence: (expression: IRExpr, role: IRExpr.OperandRole) {
        switch self {
        case .selection(_, let sequence, _): (sequence, .ordinary(0))
        case .fold(let fold): (fold.sequence, .fold(.sequence))
        }
    }

    var body: (expression: IRExpr, role: IRExpr.OperandRole) {
        switch self {
        case .selection(_, _, let predicate): (predicate, .ordinary(1))
        case .fold(let fold): (fold.body, .fold(.body))
        }
    }
}

private enum ExpressionCheckTask {
    case check(IRExpr, expected: CompiledValueType)
    case nextUnionAlternative
    case acceptUnionAlternative
    case boundValue(BinderID, BoundValueCheck, expected: CompiledValueType)
    case call(IRExpr, CompiledFormalOperator, [CompiledFormalCallArgument], expected: CompiledValueType)
    case enterCall(IRExpr, CompiledFormalOperator, [CompiledFormalCallArgument], expected: CompiledValueType)
    case finishOperator(OperatorBodyCheck)
    case completeOperator(OperatorBodyCheck, body: IRExpr, result: CompiledValueType)
    case leaveCall(PendingCallCheck)
    case refineCallCaptures(CompiledFormalOperator, CheckedCallResult)
    case refineCapture(BinderID, original: CompiledValueType, refined: CompiledValueType)
    case forwardCallbacks(CheckedCallResult)
    case completeCall(IRExpr, CheckedOperatorCall, expected: CompiledValueType)
    case reconcile(IRExpr, IRExpr, expected: CompiledValueType)
    case finishCheckedOperands(expected: CompiledValueType)
    case finish(expected: CompiledValueType)
    case completeOccurrence(CheckedType)
    case retainStructuredOperand(IRExpr.OperandRole)
    case caseOperands(CompiledCase.OperandRole?, type: CompiledValueType, expected: CompiledValueType)
    case caseValue(CompiledCase.OperandRole?, expected: CompiledValueType)
    case variantArm(index: Int, type: CompiledValueType, expected: CompiledValueType)
    case variantArmValue(index: Int, expected: CompiledValueType)
    case recordFields(ArraySlice<CompiledRecordEntry>, expected: CompiledValueType)
    case finishRecord(expected: CompiledValueType)
    case finishTuple(expected: CompiledValueType)
    case tupleProjectionLiteral(IRExpr)
    case tupleProjectionContext(index: Int, expected: CompiledValueType)
    case finishTupleAccess(index: Int, expected: CompiledValueType)
    case finishAssertView(FormalValueShape, expected: CompiledValueType)
    case updateKey(expected: CompiledValueType)
    case updateValue(expected: CompiledValueType)
    case finishUpdate(expected: CompiledValueType)
    case applicationKey(expected: CompiledValueType)
    case applicationSource(expected: CompiledValueType)
    case finishApplication(expected: CompiledValueType)
    case recordContext(expected: CompiledValueType)
    case finishRecordAccess(expected: CompiledValueType)
    case finishSequenceOperation(expected: CompiledValueType)
    case sequenceContext(element: CompiledValueType, source: IRExpr)
    case sequenceBodyContext(SequenceBodyCheck, expected: CompiledValueType)
    case bindSequenceBody(SequenceBodyCheck, item: CompiledValueType, expected: CompiledValueType)
    case sequenceBodyResult(SequenceBodyCheck, item: CompiledValueType, expected: CompiledValueType)
    case refineBodySequence(SequenceBodyCheck, item: CompiledValueType, result: CompiledValueType, expected: CompiledValueType)
    case domainArgument(isFunction: Bool, expected: CompiledValueType)
    case sequenceValue(IRExpr, expected: CompiledValueType)
    case sequenceReplacement(IRExpr)
    case finishSequenceConstruction(expected: CompiledValueType)
    case membership(expected: CompiledValueType)
    case finishMembership(expected: CompiledValueType)
    case comparison(expected: CompiledValueType)
    case subset(expected: CompiledValueType)
    case setOperands(IRExpr, IRExpr, expected: CompiledValueType)
    case bind(BinderID)
    case letBody(BinderID, IRExpr, expected: CompiledValueType)
    case finishLetBody(BinderID, IRExpr, original: CompiledValueType?, expected: CompiledValueType)
    case restoreValueBinding(SavedValueBinding)
    case finishArgument(BinderID, ArgumentRefinement)
    case finishBindingDomain(BinderID)
    case bindDomain(BinderID, retainElement: Bool)
    case refineDomain(IRExpr, BinderID)
    case finishSetPredicate(choosing: Bool)
    case refineDomainKey(expected: CompiledValueType)
    case finishUnaryCollection(expected: CompiledValueType)
    case finishFunctionSet(expected: CompiledValueType)
    case finishRandomSubset(expected: CompiledValueType)
    case finishRandomElement(expected: CompiledValueType)
    case set
    case setElements(ArraySlice<IRExpr>, element: CompiledValueType)
    case mergeSetElement(ArraySlice<IRExpr>, previous: CompiledValueType)
    case dictionary
    case result(CompiledValueType)
    case discard
    case retainOperand(Int)
}

private enum CheckedNodePlan<Node> {
    case leaf(Node)
    case children([Node], binder: BinderID? = nil, build: (inout TypeChecker, [Node]) throws -> Node)
}

private enum NodeCheckTask<Node> {
    case visit(Node)
    case finish(CheckedNodePlan<Node>, input: CompiledValueType?)
}

/// Checks declaration-local types and resolves dependent expressions before generation.
package struct TypeChecker: Sendable {
    package static let maximumActiveSpecializations = 256

    package private(set) var variables: [VariableID: CompiledValueType] = [:]
    private var bindings: [BinderID: CompiledValueType] = [:]
    private var actionBinders: Set<BinderID> = []
    package let inputs: CompiledTypeInputs
    package var enums: CompiledEnums { inputs.types.enums }
    package var namedDomains: [String: Set<CompiledValue>] { inputs.types.namedDomains }
    package var namedRepresentations: [String: CompiledValueType] { inputs.types.namedRepresentations }
    private var bindingSources: [BinderID: IRExpr] = [:]
    private var argumentSources: [BinderID: ArgumentSource] = [:]
    private var activeArgumentRefinements: Set<ArgumentRefinement> = []
    private var activeBindingRefinements: Set<BinderID> = []
    private var bindingDomains: [BinderID: Set<CompiledValue>] = [:]
    private var specializationResults: [CheckedOperatorSpecialization: CompiledValueType] = [:]
    private var activeOperators: Set<CheckedOperatorSpecialization> = []
    private var localCaptures: [OperatorID: [BinderID: CompiledValueType]] = [:]
    private var boundOperators: [OperatorID: CheckedCallbackBinding] = [:]
    private var callbackUses: [OperatorID: [CheckedCallResult]] = [:]
    fileprivate func captures(of operation: CompiledFormalOperator) -> (
        bindings: [BinderID: CompiledValueType], callbacks: [OperatorID: CheckedCallbackIdentity]
    ) {
        let id = operation.declarationID
        let dependencies = inputs.semantics.operators.dependencies[id]
        let valuesInScope: [BinderID: CompiledValueType]
        switch operation {
        case .lambda:
            let required = dependencies?.bindings ?? []
            valuesInScope = bindings.filter { required.contains($0.key) }
        case .reference:
            valuesInScope = localCaptures[id] ?? [:]
        }
        var values = valuesInScope
        var callbacks: [OperatorID: CheckedCallbackIdentity] = [:]
        let requiredOperators = (dependencies?.operators ?? []).union([id])
        for dependency in requiredOperators.sorted(by: { $0.ordinal < $1.ordinal }) {
            if let callback = boundOperators[dependency] { callbacks[dependency] = callback.identity }
            values.merge(localCaptures[dependency] ?? [:]) { current, _ in current }
        }
        return (values, callbacks)
    }

    private mutating func recordCallback(_ id: OperatorID, call: CheckedCallResult) {
        if !(callbackUses[id] ?? []).contains(where: { existing in
            existing.call.result == call.call.result && existing.call.specialization.arguments == call.call.specialization.arguments
        }) {
            callbackUses[id, default: []].append(call)
        }
    }

    package init(inputs: CompiledTypeInputs) throws {
        self.inputs = inputs
        variables = inputs.variableTypes
        for parameter in inputs.layout.parameters {
            bindings[parameter.binder] = inputs.bindingTypes[parameter.binder]
        }
        for domainBindings in inputs.semantics.behavior.actions.map(\.bindings)
            + inputs.semantics.behavior.temporalProperties.map(\.bindings) {
            for binding in domainBindings {
                actionBinders.insert(binding.binder)
                let hint = inputs.bindingTypes[binding.binder] ?? .unknown
                let inferred = try (binding.literalMembers ?? []).reduce(hint) { try CompiledValueType.merge($0, literal($1, expected: hint)) }
                bindingDomains[binding.binder] = binding.literalMembers.map(Set.init)
                bindings[binding.binder] = try CompiledValueType.merge(bindings[binding.binder] ?? .unknown, inferred)
            }
        }
    }

    package mutating func checkProgram() throws -> CheckedIR {
        var checkingRegisterInitializations: [CheckingRegisterID: IRExpr] = [:]
        for register in inputs.layout.checkingRegisters {
            guard let type = inputs.checkingRegisterTypes[register.id], type.resolved,
                  let initial = inputs.semantics.behavior.checkingRegisterInitializations[register.id] else {
                throw CompiledValueType.unresolvedDiagnostic(inputs.checkingRegisterTypes[register.id] ?? .unknown,
                    at: "checkingRegisters.\(register.reference.name)")
            }
            do {
                checkingRegisterInitializations[register.id] = try checkOperand(initial, expected: type)
            } catch let diagnostic as CompilationDiagnostic {
                throw Self.contextualDiagnostic("checkingRegisters.\(register.reference.name).initialization",
                    causedBy: diagnostic, sourceSpan: register.reference.sourceSpan)
            }
        }
        var parameterDomains: [BinderID: IRExpr] = [:]
        for parameter in inputs.layout.parameters {
            guard let type = bindings[parameter.binder], type.resolved,
                  let domain = inputs.semantics.behavior.parameterDomains[parameter.binder] else {
                throw CompiledValueType.unresolvedDiagnostic(bindings[parameter.binder] ?? .unknown,
                    at: "parameters.\(parameter.reference.name)")
            }
            do {
                parameterDomains[parameter.binder] = try checkOperand(domain, expected: .set(type))
            } catch let diagnostic as CompilationDiagnostic {
                throw Self.contextualDiagnostic("parameters.\(parameter.reference.name).domain",
                    causedBy: diagnostic, sourceSpan: parameter.reference.sourceSpan)
            }
        }
        var initializations: [(variable: VariableID, initialization: CompiledVariableInitialization)] = []
        let scenarios = try inputs.semantics.behavior.validationScenarios.map { scenario in
            var values: [BinderID: IRExpr] = [:]
            for (binder, value) in scenario.bindings {
                guard let type = bindings[binder],
                      let parameter = inputs.layout.parameters.first(where: { $0.binder == binder }) else {
                    throw CompiledValueType.unresolvedDiagnostic(.unknown, at: "validation.\(scenario.name)")
                }
                do {
                    values[binder] = try checkOperand(value, expected: type)
                } catch let diagnostic as CompilationDiagnostic {
                    throw Self.contextualDiagnostic("validation.\(scenario.name).\(parameter.reference.name)",
                        causedBy: diagnostic)
                }
            }
            return CompiledValidationScenario(publicActionNames: scenario.publicActionNames, name: scenario.name, displayLabel: scenario.displayLabel,
                bindings: values,
                expectations: scenario.expectations, deadlockExpectation: scenario.deadlockExpectation,
                behavior: scenario.behavior, checkingMode: scenario.checkingMode, symmetry: scenario.symmetry,
                fairnessProfileIndex: scenario.fairnessProfileIndex,
                view: try scenario.view.map { try checkView($0, at: "validation.\(scenario.name).view") },
                postcondition: try scenario.postcondition.map { postcondition in
                    try postcondition.map { try checkOperand($0, expected: .bool) }
                })
        }
        var invariants: [CompiledStatePredicate] = []
        var reachabilityProperties: [CompiledStatePredicate] = []
        var temporalProperties: [CompiledTemporal<CompiledStateQuery>] = []
        var constraint: CompiledStateQuery?
        var actionConstraint: CompiledStateQuery?
        var assume: CompiledStateQuery?
        let declarations = Dictionary(uniqueKeysWithValues: inputs.layout.variables.map { ($0.id, $0.declaration) })
        for initialization in inputs.semantics.behavior.initializations {
            guard let declaration = declarations[initialization.variable] else {
                throw CompiledValueType.diagnostic("initialization", "missing variable declaration")
            }
            do {
                let expected = variables[initialization.variable] ?? .unknown
                let inferred: CompiledValueType
                switch initialization.initialization {
                case .value(let expression):
                    let checked = try checkOperand(expression, expected: expected)
                    initializations.append((initialization.variable, .value(checked)))
                    inferred = checked.resultType
                case .memberOf(let domain):
                    let checked = try checkOperand(domain, expected: .set(expected))
                    initializations.append((initialization.variable, .memberOf(checked)))
                    inferred = try element(checked.resultType)
                }
                variables[initialization.variable] = try CompiledValueType.merge(expected, inferred)
            } catch let diagnostic as CompilationDiagnostic {
                throw Self.contextualDiagnostic("variables.\(declaration.name).initialization", causedBy: diagnostic)
            }
            guard declaration.origin == .source else { continue }
            guard let type = variables[initialization.variable], type.resolved else {
                throw CompilationDiagnostic(code: .unresolvedGeneratedValueShape, stage: .validation,
                    path: "nativeMachine.variables.\(declaration.name)",
                    expected: "a complete type from the declaration or its initializer",
                    actual: "the initializer leaves part of the variable type unknown",
                    nextSafeAction: "Add a concrete type to the variable declaration or use a typed initializer; other declarations and later assignments do not infer its type.")
            }
        }
        let actions = try inputs.semantics.behavior.actions.checkingOperands { action in
            do {
                let actionBindings = try action.bindings.map { binding in
                    try binding.map { try checkOperand($0, expected: .set(bindings[binding.binder] ?? .unknown)) }
                }
                let body = try checkAction(action.body)
                _ = try body.map { expression in
                    try Self.requireResolvedTypes(in: expression)
                    return expression
                }
                return (actionBindings, body)
            }
            catch let diagnostic as CompilationDiagnostic {
                throw Self.contextualDiagnostic("actions.\(action.declaration.name)", causedBy: diagnostic)
            }
        }
        for invariant in inputs.semantics.behavior.invariants {
            do { invariants.append(try invariant.map { try checkOperand($0, expected: .bool) }) }
            catch let diagnostic as CompilationDiagnostic {
                throw Self.contextualDiagnostic("invariants.\(invariant.name)", causedBy: diagnostic)
            }
        }
        for property in inputs.semantics.behavior.reachabilityProperties {
            do { reachabilityProperties.append(try property.map { try checkOperand($0, expected: .bool) }) }
            catch let diagnostic as CompilationDiagnostic {
                throw Self.contextualDiagnostic("reachabilityProperties.\(property.name)", causedBy: diagnostic)
            }
        }
        for property in inputs.semantics.behavior.temporalProperties {
            do {
                let domainBindings = try property.bindings.map { binding in
                    let expected = bindings[binding.binder] ?? .unknown
                    let checked = try binding.map { try checkOperand($0, expected: .set(expected)) }
                    bindings[binding.binder] = try CompiledValueType.merge(expected, element(checked.domain.resultType))
                    return checked
                }
                let expression = try property.expression.map { predicate in
                    try predicate.map { try checkOperand($0, expected: .bool) }
                }
                temporalProperties.append(.init(id: property.id, name: property.name,
                    expression: expression, bindings: domainBindings))
            } catch let diagnostic as CompilationDiagnostic {
                throw Self.contextualDiagnostic("temporalProperties.\(property.name)", causedBy: diagnostic)
            }
        }
        constraint = try inputs.semantics.behavior.constraint.map {
            try checkModelPredicate($0, named: "constraint")
        }
        actionConstraint = try inputs.semantics.behavior.actionConstraint.map {
            try checkModelPredicate($0, named: "actionConstraint")
        }
        assume = try inputs.semantics.behavior.assume.map {
            try checkModelPredicate($0, named: "assume")
        }
        for variable in inputs.layout.variables {
            guard let type = variables[variable.id], type.resolved else {
                throw CompiledValueType.unresolvedDiagnostic(variables[variable.id] ?? .unknown,
                    at: "variables.\(variable.declaration.name)")
            }
        }
        let authoredAlgorithm = try inputs.authoredAlgorithm.map { try checkAuthoredAlgorithm($0) }
        var bindingTypes = Dictionary(uniqueKeysWithValues: inputs.layout.parameters.map {
            ($0.binder, bindings[$0.binder]!)
        })
        for binder in actionBinders.sorted(by: { $0.ordinal < $1.ordinal }) {
            let type = bindings[binder] ?? .unknown
            guard type.resolved else {
                let name = inputs.bindings.binderName(binder) ?? String(binder.ordinal)
                throw CompiledValueType.unresolvedDiagnostic(type, at: "bindings.\(name)")
            }
            bindingTypes[binder] = type
        }
        // Generated storage, such as a procedure stack, can obtain its element
        // type from the lowered operations that construct it. Finish only those
        // initializers; authored declarations already have complete types.
        for index in initializations.indices {
            let initialization = initializations[index]
            let type = variables[initialization.variable]!
            let expected: CompiledValueType
            switch initialization.initialization {
            case .memberOf: expected = .set(type)
            case .value: expected = type
            }
            initializations[index].initialization = try initialization.initialization.map { expression in
                if expression.resultType == expected && expression.computationType.resolved { return expression }
                let source: IRExpr
                switch inputs.semantics.behavior.initializations[index].initialization {
                case .value(let value), .memberOf(let value): source = value
                }
                return try checkOperand(source, expected: expected)
            }
        }
        let refinements = try inputs.refinements.map { refinement in
            let declarations = refinement.abstract.layout.variables
            guard declarations.count == refinement.variableMappings.count else {
                throw CompilationDiagnostic(code: .incompleteRefinementMapping, stage: .binding,
                    path: "refinements.\(refinement.name).mappings",
                    expected: "one mapping for each abstract variable", actual: "mapping count differs",
                    nextSafeAction: "Map every abstract variable before generating native code.")
            }
            let mappings = try zip(declarations, refinement.variableMappings).map { variable, mapping in
                do {
                    return try mapping.map {
                        try checkOperand($0, expected: refinement.abstract.variableTypes[variable.id]!)
                    }
                } catch let diagnostic as CompilationDiagnostic {
                    throw Self.contextualDiagnostic("refinements.\(refinement.name).mappings.\(variable.declaration.name)",
                        causedBy: diagnostic)
                }
            }
            return CompiledRefinementProgram(id: refinement.id, name: refinement.name, instance: refinement.instance,
                operator: refinement.operator, abstract: refinement.abstract,
                variableMappings: mappings)
        }
        let generatedRefinements = try inputs.generatedRefinements.map { refinement in
            try refinement.mapBindings { binding in
                try binding.map { expression in try checkOperand(expression, expected: binding.expectedType ?? .unknown) }
            }
        }
        let behavior = CompiledBehavior(
            checkDeadlock: inputs.semantics.behavior.checkDeadlock,
            parameterDomains: parameterDomains,
            checkingRegisterInitializations: checkingRegisterInitializations,
            namedViews: try inputs.semantics.behavior.namedViews.map { ($0.name, try checkView($0.expression, at: "views.\($0.name)")) },
            namedPostconditions: try inputs.semantics.behavior.namedPostconditions.map { postcondition in
                try postcondition.map { try checkOperand($0, expected: .bool) }
            },
            validationScenarios: scenarios,
            initializations: initializations,
            initialInvariant: inputs.semantics.behavior.initialInvariant,
            actions: actions,
            enabledActionIndices: inputs.semantics.behavior.enabledActionIndices,
            enabledActionDependencies: inputs.semantics.behavior.enabledActionDependencies,
            invariants: invariants,
            reachabilityProperties: reachabilityProperties,
            temporalProperties: temporalProperties,
            fairness: try inputs.semantics.behavior.fairness.map { condition in
                try condition.map { try checkOperand($0, expected: .unknown) }
            },
            fairnessProfiles: try inputs.semantics.behavior.fairnessProfiles.map { profile in
                .init(name: profile.name, operatorName: profile.operatorName,
                    excludedActions: profile.excludedActions,
                    fairness: try profile.fairness.map { condition in
                        try condition.map { try checkOperand($0, expected: .unknown) }
                    })
            },
            constraint: constraint,
            actionConstraint: actionConstraint,
            assume: assume)
        let replacements = try inputs.semantics.formalModuleReplacements.map {
            CompiledFormalModuleReplacement(moduleName: $0.moduleName, operatorName: $0.operatorName,
                definitionName: $0.definitionName, expression: try checkOperand($0.expression, expected: .unknown))
        }
        return CheckedIR(behavior: behavior, formalModuleReplacements: replacements, authoredAlgorithm: authoredAlgorithm,
            refinements: refinements, generatedRefinements: generatedRefinements, variableTypes: variables, bindingTypes: bindingTypes)
    }

    private mutating func checkAuthoredAlgorithm(_ plan: CompiledAuthoredPlusCalAlgorithmPlan) throws -> CompiledAuthoredPlusCalAlgorithmPlan {
        let storedTypes = variables
        defer { variables = storedTypes }
        let shared = try plan.shared.map { try checkAuthoredState($0) }
        if !plan.processes.isEmpty {
            let locals = plan.processes.flatMap { $0.locals.map(\.variable) }
                + plan.procedures.flatMap { $0.locals.map(\.variable) + $0.parameterVariables }
            for variable in locals {
                guard case .dictionary(_, let value)? = storedTypes[variable] else {
                    throw CompiledValueType.diagnostic("authoredPlusCal.locals", "missing process-local storage type")
                }
                variables[variable] = value
            }
        }
        for procedure in plan.procedures {
            for (binder, variable) in zip(procedure.parameters, procedure.parameterVariables) {
                bindings[binder] = variables[variable]
                actionBinders.insert(binder)
            }
        }
        let procedures = try plan.procedures.map { procedure in
            try CompiledAuthoredPlusCalProcedure(id: procedure.id, parameters: procedure.parameters,
                parameterVariables: procedure.parameterVariables,
                locals: procedure.locals.map { try checkAuthoredState($0) },
                steps: procedure.steps.map { try checkAuthoredStep($0, procedures: plan.procedures) })
        }
        let processes = try plan.processes.map { process in
            let member = inputs.bindingTypes[process.binder] ?? .unknown
            let domain = try checkOperand(process.domain, expected: .set(member))
            bindings[process.binder] = try element(domain.resultType)
            actionBinders.insert(process.binder)
            return try CompiledAuthoredPlusCalProcess(name: process.name, binder: process.binder, swiftType: process.swiftType,
                fixedID: process.fixedID.map { try checkOperand($0, expected: member) }, domain: domain, fairness: process.fairness,
                fairnessExcludedSteps: process.fairnessExcludedSteps,
                locals: process.locals.map { try checkAuthoredState($0) },
                steps: process.steps.map { try checkAuthoredStep($0, procedures: plan.procedures) })
        }
        return try .init(algorithmName: plan.algorithmName, name: plan.name, sequentialFairness: plan.sequentialFairness,
            shared: shared, procedures: procedures, processes: processes,
            sequentialSteps: plan.sequentialSteps.map { try checkAuthoredStep($0, procedures: plan.procedures) },
            properties: plan.properties, translatorOwnedPropertyNames: plan.translatorOwnedPropertyNames)
    }

    private mutating func checkAuthoredState(_ state: CompiledAuthoredPlusCalState) throws -> CompiledAuthoredPlusCalState {
        let type = variables[state.variable] ?? .unknown
        let initialization: CompiledAuthoredPlusCalState.Initialization
        switch state.initialization {
        case .expression(let value): initialization = .expression(try checkOperand(value, expected: type))
        case .memberOf(let domain): initialization = .memberOf(try checkOperand(domain, expected: .set(type)))
        }
        return .init(variable: state.variable, initialization: initialization)
    }

    private mutating func checkAuthoredStep(_ step: CompiledAuthoredPlusCalStep,
                                          procedures: [CompiledAuthoredPlusCalProcedure]) throws -> CompiledAuthoredPlusCalStep {
        try .init(label: step.label, statements: checkNodes(step.statements) { try $0.authoredStatementPlan($1, procedures: procedures) },
            loopCondition: step.loopCondition.map { try checkOperand($0, expected: .bool) })
    }

    private mutating func checkAuthoredAssignment(_ target: CompiledAuthoredPlusCalLValue,
                                                value: IRExpr) throws -> CompiledAuthoredPlusCalAssignment {
        let read = try checkOperand(target.expression)
        return .init(target: target.resolvingRead(read), value: try checkOperand(value, expected: read.resultType))
    }

    private mutating func authoredStatementPlan(_ statement: CompiledAuthoredPlusCalStatement,
                                               procedures: [CompiledAuthoredPlusCalProcedure]) throws -> CheckedNodePlan<CompiledAuthoredPlusCalStatement> {
        switch statement {
        case .when(let condition): return .leaf(.when(try checkOperand(condition, expected: .bool)))
        case .assert(let condition): return .leaf(.assert(try checkOperand(condition, expected: .bool)))
        case .set(let target, let value):
            let assignment = try checkAuthoredAssignment(target, value: value)
            return .leaf(.set(target: assignment.target, value: assignment.value))
        case .parallel(let assignments):
            return .leaf(.parallel(try assignments.map { try checkAuthoredAssignment($0.target, value: $0.value) }))
        case .letBinding(let binder, let value, let body):
            return try boundNode(binder, source: value, isDomain: false, children: body) { .letBinding(variable: binder, value: $0, $1) }
        case .with(let binder, let domain, let body):
            return try boundNode(binder, source: domain, isDomain: true, children: body) { .with(variable: binder, source: $0, $1) }
        case .ifElse(let condition, let yes, let no):
            let checked = try checkOperand(condition, expected: .bool)
            let split = yes.count
            return .children(yes + no) { _, children in .ifElse(checked, Array(children.prefix(split)), Array(children.dropFirst(split))) }
        case .either(let left, let right):
            let split = left.count
            return .children(left + right) { _, children in .either(Array(children.prefix(split)), Array(children.dropFirst(split))) }
        case .call(let target, let arguments):
            guard let procedure = procedures.first(where: { $0.id == target }), procedure.parameters.count == arguments.count else {
                throw CompiledValueType.diagnostic("authoredPlusCal.call", "unresolved procedure signature")
            }
            return .leaf(.call(target: target, arguments: try zip(arguments, procedure.parameters).map {
                try checkOperand($0.0, expected: bindings[$0.1] ?? .unknown)
            }))
        case .goto, .return, .skip: return .leaf(statement)
        }
    }

    private mutating func boundNode<Node>(_ binder: BinderID, source: IRExpr, isDomain: Bool,
                                          children: [Node], build: @escaping (IRExpr, [Node]) -> Node) throws -> CheckedNodePlan<Node> {
        actionBinders.insert(binder)
        bindingSources[binder] = isDomain ? source : .setLiteral([source])
        bindingDomains[binder] = isDomain ? literalDomain(source) : literalValues(source)
        let input = bindings[binder] ?? .unknown
        let checked = try checkOperand(source, expected: isDomain ? .set(input) : input)
        bindings[binder] = isDomain ? try element(checked.resultType) : checked.resultType
        return .children(children, binder: binder) { checker, body in
            let type = checker.bindings[binder]!
            return try build(checker.refineOperand(checked, from: source, expected: isDomain ? .set(type) : type), body)
        }
    }

    private mutating func checkNodes<Node>(_ roots: [Node],
        plan: (inout TypeChecker, Node) throws -> CheckedNodePlan<Node>) throws -> [Node] {
        var pending = roots.reversed().map(NodeCheckTask.visit)
        var results: [Node] = []
        // Each case runs in its own closure, so a debug build gives its locals their own frame, popped before the next
        // task; one frame holding every case's locals took 272 KB of the caller's stack. `return` in a case ends the task.
        while let task = pending.popLast() {
            let branch: CheckedNodePlan<Node>
            switch task {
            case .visit(let node):
                branch = try plan(&self, node)
            case .finish(let saved, let input):
                guard case .children(let children, let binder, let build) = saved else {
                    throw CompiledValueType.diagnostic("checking", "expected an unfinished statement")
                }
                let body = Array(results.suffix(children.count))
                results.removeLast(children.count)
                // A later read can refine a binder. Recheck its earlier occurrences at that type.
                if binder.flatMap({ bindings[$0] }) == input {
                    results.append(try build(&self, body))
                    continue
                }
                branch = saved
            }
            switch branch {
            case .leaf(let checked):
                results.append(checked)
            case .children(let children, let binder, _):
                pending.append(.finish(branch, input: binder.flatMap { bindings[$0] }))
                pending.append(contentsOf: children.reversed().map(NodeCheckTask.visit))
            }
        }
        return results
    }

    package func resolutionScope(_ expression: IRExpr, expected: CompiledValueType?) throws -> IRExpr {
        var scope = self
        let checked = try scope.checkOperand(expression, expected: expected ?? .unknown)
        guard checked.resultType.resolved else {
            throw CompiledValueType.unresolvedDiagnostic(checked.resultType, at: "resolution")
        }
        guard checked.computationType.resolved else {
            throw CompiledValueType.unresolvedDiagnostic(checked.computationType, at: "resolution")
        }
        return checked
    }

    private func checkedOccurrence(_ expression: IRExpr, annotation: CheckedType) -> IRExpr {
        let operation: CompiledOperation
        if let call = annotation.call {
            let origin: OperatorID?
            switch expression.operation {
            case .operatorApplication(.reference(let id, _), _), .operatorReference(let id): origin = id
            case .functionApply: origin = expression.children[0].referencedOperator
            default: origin = nil
            }
            operation = .checkedCall(call, origin: origin, operatorParameters: Set(boundOperators.keys))
        } else {
            operation = expression.operation
        }
        let computation = IRExpr(operation: operation,
            resultType: annotation.computationType, children: annotation.children)
        guard annotation.type != computation.resultType else { return computation }
        return .init(operation: .convert, resultType: annotation.type, children: [computation])
    }

    private mutating func refineOperand(
        _ checked: IRExpr, from expression: IRExpr, expected: CompiledValueType
    ) throws -> IRExpr {
        if checked.resultType == expected { return checked }
        return try checkOperand(expression, expected: expected)
    }

    package func type(of expression: IRExpr, expected: CompiledValueType? = nil) throws -> CompiledValueType {
        var inference = self
        let result = try inference.checkOperand(expression, expected: expected ?? .unknown).resultType
        guard result.resolved else { throw CompiledValueType.unresolvedDiagnostic(result, at: "expression") }
        return result
    }

    /// Selects contextual type information without admitting a conversion. Both
    /// expressions must subsequently prove that they can inhabit this shape.
    private static func operandContext(_ lhs: CompiledValueType, _ rhs: CompiledValueType) throws -> CompiledValueType {
        switch (lhs, rhs) {
        case (.set(let a), .set(let b)): return .set(try operandContext(a, b))
        case (.array(let a), .array(let b)): return .array(try operandContext(a, b))
        case (.dictionary(let ak, let av), .dictionary(let bk, let bv)):
            return .dictionary(try operandContext(ak, bk), try operandContext(av, bv))
        case (.tuple(let a), .tuple(let b)) where a.count == b.count:
            return .tuple(try zip(a, b).map { try operandContext($0, $1) })
        case (.record(let a), .record(let b)) where a.map(\.name) == b.map(\.name):
            return .record(try zip(a, b).map { .init(name: $0.name, type: try operandContext($0.type, $1.type)) })
        case (.oneOf, _), (.union, _): return lhs
        case (_, .oneOf), (_, .union): return rhs
        case (.named(let wrapped), .named(let optional)) where optional == wrapped + "?": return rhs
        case (.named(let optional), .named(let wrapped)) where optional == wrapped + "?": return lhs
        case (.named, .named): return try CompiledValueType.merge(lhs, rhs)
        case (.finite, _): return lhs
        case (_, .finite): return rhs
        case (.named, _): return lhs
        case (_, .named): return rhs
        default: return try CompiledValueType.merge(lhs, rhs)
        }
    }

    /// The fields of a variant case's record and their types: the tag, then the payload tuple or labelled values.
    private static func variantFields(_ declared: CompiledVariantCase) -> [CompiledFieldType] {
        var fields = [CompiledFieldType(name: declared.tagField, type: .string)]
        if let labels = declared.labels {
            fields += zip(labels, declared.payload).map { CompiledFieldType(name: $0, type: $1) }
        } else if !declared.payload.isEmpty {
            fields.append(.init(name: CompiledVariantCase.valuesField, type: .tuple(declared.payload)))
        }
        return fields
    }

    private func checkedType(
        _ source: CompiledValueType, expected: CompiledValueType, operandContexts: [CompiledValueType] = []
    ) throws -> CheckedType {
        if inputs.types.canProjectRead(source, to: expected) {
            return .init(type: expected, computationType: source, operandContexts: operandContexts)
        }
        let type = try CompiledValueType.merge(source, expected)
        return .init(type: type, computationType: type, operandContexts: operandContexts)
    }

    private func checkedType(_ source: CompiledValueType, expected: CompiledValueType, children: [IRExpr]) throws -> CheckedType {
        let checked = try checkedType(source, expected: expected)
        return .init(type: checked.type, computationType: checked.computationType, children: children)
    }

    private func projectionStorageType(_ source: CompiledValueType, expected: CompiledValueType) throws -> CompiledValueType {
        if inputs.types.canProjectRead(source, to: expected) { return source }
        return try Self.operandContext(source, expected)
    }

    private func sequenceContext(_ source: CompiledValueType, element expected: CompiledValueType) throws -> CompiledValueType {
        switch source {
        case .array(let element): return .array(expected == .unknown ? element : expected)
        case .dictionary(.int, let element): return .dictionary(.int, expected == .unknown ? element : expected)
        case .unknown: return .array(expected)
        default: throw CompiledValueType.diagnostic("sequence", "expected an array or integer-keyed function, received \(source.swiftType)")
        }
    }

    private func sequenceElementType(_ source: CompiledValueType) throws -> CompiledValueType {
        switch source {
        case .array(let element), .dictionary(.int, let element): return element
        default: throw CompiledValueType.diagnostic("sequence", "invalid sequence representation")
        }
    }

    private mutating func checkModelPredicate(_ predicate: CompiledStateQuery,
        named name: String) throws -> CompiledStateQuery {
        let offsets = predicate.clauseSourceOffsets
        guard !offsets.isEmpty else {
            do { return try predicate.map { try checkOperand($0, expected: .bool) } }
            catch let diagnostic as CompilationDiagnostic {
                throw Self.contextualDiagnostic(name, causedBy: diagnostic)
            }
        }
        var clauses: [IRExpr] = []
        var first = predicate.expression
        for _ in 1..<offsets.count {
            guard case .and = first.operation, first.children.count == 2 else {
                throw CompiledValueType.diagnostic(name, "invalid predicate clause structure")
            }
            clauses.append(first.children[1])
            first = first.children[0]
        }
        clauses.append(first)
        var checked: [IRExpr] = []
        for (index, clause) in clauses.reversed().enumerated() {
            do { checked.append(try checkOperand(clause, expected: .bool)) }
            catch let diagnostic as CompilationDiagnostic {
                let sourceSpan = offsets[index].map {
                    CompilerSourceSpan(location: .utf8Offset($0), utf8Length: 0)
                }
                throw Self.contextualDiagnostic("\(name)[\(index)]", causedBy: diagnostic,
                    sourceSpan: sourceSpan)
            }
        }
        let expression = checked.dropFirst().reduce(checked[0]) {
            .init(operation: .and, resultType: .bool, children: [$0, $1])
        }
        return .init(expression: expression, enabledActions: predicate.enabledActions)
    }

    private static func contextualDiagnostic(_ context: String, causedBy cause: CompilationDiagnostic,
        sourceSpan: CompilerSourceSpan? = nil) -> CompilationDiagnostic {
        var located = CompilationDiagnostic(code: cause.code, stage: cause.stage,
              path: "nativeMachine.\(context) → \(cause.path)",
              expected: cause.expected, actual: cause.actual, nextSafeAction: cause.nextSafeAction)
        located.sourceOffset = cause.sourceOffset
        if case .utf8Offset(let offset) = sourceSpan?.location { located.sourceOffset = offset }
        return located
    }

    private static func requireResolvedTypes(in expression: IRExpr) throws {
        var pending = [expression]
        while let current = pending.popLast() {
            for type in [current.resultType, current.computationType] where !type.resolved {
                throw CompiledValueType.unresolvedDiagnostic(type, at: "expression.\(current.operation.diagnosticName)")
            }
            pending.append(contentsOf: current.children)
        }
    }

    private func element(_ type: CompiledValueType) throws -> CompiledValueType {
        switch type {
        case .set(let value), .array(let value): return value
        case .unknown: return .unknown
        default: throw CompiledValueType.diagnostic("domain", "expected collection, found \(type.swiftType)")
        }
    }

    private func literal(_ value: CompiledValue, expected: CompiledValueType = .unknown) throws -> CompiledValueType {
        if let alternatives = expected.unionAlternatives {
            let matches = alternatives.filter { (try? literal(value, expected: $0)) != nil }
            guard matches.count == 1 else { throw CompiledValueType.diagnostic("union", "literal must belong to exactly one union alternative") }
            return expected
        }
        if case .finite(let members) = expected {
            guard members.contains(value) else { throw CompiledValueType.diagnostic("finiteValue", "literal is outside the declared union domain") }
            return expected
        }
        if case .named(let name) = expected {
            if let domain = namedDomains[name], !domain.contains(value) {
                throw CompiledValueType.diagnostic("namedValue", "literal is outside the declared domain of \(name)")
            }
            switch value {
            case .integer, .string, .constant: return expected
            default: break
            }
        }
        let result: CompiledValueType
        switch value {
        case .integer: result = .int
        case .boolean: result = .bool
        case .string: result = .string
        case .constant: result = .modelValue
        case .controlLocation: result = .controlLocation
        case .set(let values):
            let hint: CompiledValueType = if case .set(let type) = expected { type } else { .unknown }
            result = .set(try values.reduce(hint) { try CompiledValueType.merge($0, literal($1, expected: hint)) })
        case .tuple(let values):
            if values.isEmpty, case .dictionary = expected {
                result = expected
            } else if case .tuple(let hints) = expected, hints.count == values.count {
                result = .tuple(try zip(values, hints).map { try literal($0, expected: $1) })
            } else {
                let hint: CompiledValueType = if case .array(let type) = expected { type } else { .unknown }
                let types = try values.map { try literal($0, expected: hint) }
                if hint == .unknown, let first = types.first, types.contains(where: { $0 != first }) {
                    result = .tuple(types)
                } else { result = .array(try types.reduce(hint, CompiledValueType.merge)) }
            }
        case .record(let record):
            let hints: [CompiledFieldType] = if case .record(let fields) = expected { fields } else { [] }
            result = .record(try record.fields.map { field in
                guard case .string(let name) = field.key else { throw CompiledValueType.diagnostic("record", "non-string field") }
                return .init(name: name, type: try literal(field.value, expected: hints.first { $0.name == name }?.type ?? .unknown))
            }.sorted { $0.name < $1.name })
        case .function(let entries):
            let hints: (CompiledValueType, CompiledValueType) = if case .dictionary(let key, let value) = expected { (key, value) } else { (.unknown, .unknown) }
            let types = try entries.reduce(hints) { result, entry in
                (try CompiledValueType.merge(result.0, literal(entry.key, expected: hints.0)), try CompiledValueType.merge(result.1, literal(entry.value, expected: hints.1)))
            }
            result = .dictionary(types.0, types.1)
        }
        return try CompiledValueType.merge(expected, result)
    }

    /// A conservative finite bound obtained from literal set construction only.
    /// A state's current initializer does not determine all future value domains.
    private func literalDomain(_ expression: IRExpr) -> Set<CompiledValue>? {
        switch expression.operation {
        case .value(.set(let values)): return values
        case .setLiteral:
            let expressions = expression.children

            return expressions.reduce(Optional(Set<CompiledValue>())) { result, expression in
                guard let result, let values = literalValues(expression) else { return nil }
                return result.union(values)
            }
        case .union:
            guard expression.children.count == 2 else { return nil }
            let lhs = expression.children[0]
            let rhs = expression.children[1]

            guard let lhs = literalDomain(lhs), let rhs = literalDomain(rhs) else { return nil }
            return lhs.union(rhs)
        case .intersection:
            guard expression.children.count == 2 else { return nil }
            let lhs = expression.children[0]
            let rhs = expression.children[1]

            // Either known operand bounds every possible intersection member.
            if let lhs = literalDomain(lhs) { return lhs }
            return literalDomain(rhs)
        case .setDifference:
            return expression.children.first.flatMap(literalDomain)
        case .setFilter(_):
            return expression.children.first.flatMap(literalDomain)
        default: return nil
        }
    }

    private func literalValues(_ expression: IRExpr) -> Set<CompiledValue>? {
        switch expression.operation {
        case .value(let value): return [value]
        case .boundValue(let binder): return bindingDomains[binder]
        default: return nil
        }
    }

    private mutating func checkAction(_ action: IRAction) throws -> IRAction {
        try checkNodes([action]) { try $0.actionPlan($1) }[0]
    }

    private mutating func actionPlan(_ action: IRAction) throws -> CheckedNodePlan<IRAction> {
        switch action {
        case .assign(let id, let expression):
            let checked = try checkOperand(expression, expected: variables[id] ?? .unknown)
            variables[id] = try CompiledValueType.merge(variables[id] ?? .unknown, checked.resultType)
            return .leaf(.assign(id, checked))
        case .unchanged: return .leaf(action)
        case .guard_(let expression):
            return .leaf(.guard_(try checkOperand(expression, expected: .bool).recordingGuard(expression.guardObservation)))
        case .and(let lhs, let rhs): return .children([lhs, rhs]) { _, children in .and(children[0], children[1]) }
        case .or(let lhs, let rhs): return .children([lhs, rhs]) { _, children in .or(children[0], children[1]) }
        case .ifElse(let condition, let lhs, let rhs):
            let checked = try checkOperand(condition, expected: .bool)
            return .children([lhs, rhs]) { _, children in .ifElse(checked, children[0], children[1]) }
        case .define(let definition, let value, let body):
            return try boundNode(definition.binder, source: value, isDomain: false, children: [body]) {
                .define(definition, $0, $1[0])
            }
        case .existsAction(let id, let domain, let body):
            return try boundNode(id, source: domain, isDomain: true, children: [body]) { .existsAction(id, $0, $1[0]) }
        }
    }

    private func captureCallArguments(
        _ arguments: [CompiledFormalCallArgument], types argumentTypes: [CompiledValueType]
    ) -> [CheckedCallArgument] {
        // Infer every argument before capturing the caller scope: a later
        // argument can establish type information used by an earlier one.
        return zip(arguments, argumentTypes).map { argument, type -> CheckedCallArgument in
            switch argument {
            case .value(let value):
                let source: ArgumentSource
                if case .boundValue(let id) = value.operation, let existing = argumentSources[id] {
                    source = existing
                } else {
                    source = .init(expression: value, scope: self)
                }
                return .value(type: type, domain: literalValues(value), source: source)
            case .operator(let operation):
                if case .reference(let target, _) = operation, let binding = boundOperators[target] {
                    return .operator(.init(forwarding: binding, from: target))
                }
                return .operator(.init(operation: operation, scope: self))
            }
        }
    }

    private func capturedValueChecks(
        _ captures: [BinderID: CompiledValueType], using resolved: [BinderID: CompiledValueType]
    ) -> [ExpressionCheckTask] {
        captures.compactMap { binder, original in
            guard let refined = resolved[binder], refined != original else { return nil }
            return .refineCapture(binder, original: original, refined: refined)
        }
    }

    private mutating func prepareOperator(
        _ operation: CompiledFormalOperator,
        arguments: [CheckedCallArgument], expected: CompiledValueType
    ) throws -> OperatorCheck {
        let captured = captures(of: operation)
        guard let definition = inputs.semantics.operators[operation.declarationID] else {
            throw CompiledValueType.diagnostic("operator", "unknown operator identity \(operation.declarationID.ordinal)")
        }
        let formalParameters = definition.parameters
        let body = definition.body
        let domain = definition.domain
        guard formalParameters.count == arguments.count else { throw CompiledValueType.diagnostic("operator", "argument count mismatch") }
        var callbackArguments: [OperatorID: CompiledFormalOperator] = [:]
        var identities = captured.callbacks
        var valueTypes: [CompiledValueType] = []
        for (parameter, argument) in zip(formalParameters, arguments) {
            switch (parameter, argument) {
            case (.value, .value(let type, _, _)):
                valueTypes.append(type)
            case (.operator(let id, let arity), .operator(let callback)):
                guard callback.operation.arity == arity else {
                    throw CompiledValueType.diagnostic("operator", "operator argument arity mismatch")
                }
                identities[id] = callback.identity
                callbackArguments[id] = callback.forwardedFrom.map { .reference($0, arity: arity) } ?? callback.operation
            case (.value, .operator):
                throw CompiledValueType.diagnostic("operator", "expected value argument")
            case (.operator, .value):
                throw CompiledValueType.diagnostic("operator", "expected operator argument")
            }
        }
        let parameters = formalParameters.compactMap(\.valueBinder)
        let resultContext = definition.declaredResultType ?? expected
        let key = CheckedOperatorSpecialization(operation: operation, arguments: valueTypes,
            resultContext: resultContext, captures: captured.bindings, callbacks: identities)
        if activeOperators.contains(where: { active in
            guard active.operation == key.operation, active.arguments.count == key.arguments.count else { return false }
            let pairs = Array(zip(active.arguments, key.arguments))
            let argumentGrowth = pairs.contains { $1.strictlyContains($0) } && pairs.allSatisfy { $0 == $1 || $1.strictlyContains($0) }
            let callbackGrowth = active.callbacks.contains { id, previous in key.callbacks[id]?.strictlyContains(previous) == true }
            return argumentGrowth || callbackGrowth
        }) {
            throw CompiledValueType.diagnostic("operator", "recursive calls require a growing family of native specializations")
        }
        // Native specialization is compile-time work, distinct from the runtime
        // recursion counter. Limit active expansion even when structural growth
        // is not recognizable (for example, changing higher-order captures).
        if !activeOperators.contains(key), activeOperators.count >= Self.maximumActiveSpecializations {
            throw CompiledValueType.diagnostic("operator", "native specialization exceeds the compiler limit of \(Self.maximumActiveSpecializations) active function shapes")
        }
        let context = try Self.operandContext(specializationResults[key] ?? .unknown, resultContext)
        if activeOperators.contains(key) {
            return .recursive(.init(specialization: key, parameters: parameters, implementation: .recursive,
                result: context, bindings: bindings, boundOperators: boundOperators, callbackUses: callbackUses, callbackArguments: callbackArguments))
        }
        activeOperators.insert(key)
        specializationResults[key] = context
        callbackUses = [:]
        for (parameter, argument) in zip(formalParameters, arguments) {
            switch (parameter, argument) {
            case (.value(let binder, _), .value(let type, let domain, let source)):
                bindings[binder] = type
                argumentSources[binder] = source
                if let domain {
                    bindingSources[binder] = .value(.set(domain)); bindingDomains[binder] = domain
                } else {
                    bindingSources.removeValue(forKey: binder); bindingDomains.removeValue(forKey: binder)
                }
            case (.operator(let id, _), .operator(let callback)):
                boundOperators[id] = callback
            default:
                throw CompiledValueType.diagnostic("operator", "argument kind changed after validation")
            }
        }
        let inputs = captured.bindings.merging(Dictionary(uniqueKeysWithValues: zip(parameters, valueTypes))) { _, parameter in parameter }
        return .body(.init(specialization: key, parameters: parameters, inputTypes: inputs, body: body, domain: domain,
            context: context, callbackArguments: callbackArguments))
    }

    private mutating func checkView(_ expression: IRExpr, at path: String) throws -> IRExpr {
        let checked = try checkOperand(expression)
        guard checked.resultType.resolved else { throw CompiledValueType.unresolvedDiagnostic(checked.resultType, at: path) }
        return checked
    }

    private mutating func checkOperand(_ expression: IRExpr, expected: CompiledValueType = .unknown) throws -> IRExpr {
        try expression.validateOperandArity()
        switch expression.operation {
        case .value where expected.unionAlternatives != nil:
            return try checkWorklist(startingWith: .check(expression, expected: expected))
        case .boundValue(let id):
            let check: BoundValueCheck
            do { check = try checkBoundValue(id, expected: expected) }
            catch let diagnostic as CompilationDiagnostic { throw annotated(diagnostic, at: expression) }
            if case .checked(let result) = check { return checkedOccurrence(expression, annotation: result) }
            return try checkWorklist(startingWith: .boundValue(id, check, expected: expected))
        case .sequenceSelect, .foldFunction, .setSum, .enabledAction, .randomSubset, .randomElement, .nextState, .stutteringStep,
             .setCheckingRegister, .printT, .printReturning, .in, .caseExpr, .letValue, .letIn, .and, .or, .not, .ifThenElse, .functionLiteral,
             .recordLiteral, .tupleLiteral, .assertView, .except, .recordAccess, .tupleAccess, .tupleDynamicAccess, .tupleLength, .tupleHead,
             .tupleTail, .tupleRemoving, .tuplePrefix, .setMap, .setFilter, .choose, .forAll, .exists, .add, .subtract, .multiply, .divide,
             .integerDivide, .modulo, .swiftQuotient, .swiftRemainder, .negate, .lessThan, .lessOrEqual, .greaterThan, .greaterOrEqual,
             .integerRange, .equal, .notEqual, .subset, .union, .intersection, .setDifference, .setLiteral, .cardinality, .powerSet,
             .sequenceSet, .unionAll, .sequenceFromSet, .functionSet, .tupleAppend, .tupleConcatenate, .operatorApplication, .functionApply,
             .domain, .sequenceFromFunction, .variantSwitch:
            return try checkWorklist(startingWith: .check(expression, expected: expected))
        case .operatorReference:
            return try checkWorklist(startingWith: .check(expression, expected: expected))
        case .tupleReplacing, .tupleSwapping:
            return try checkWorklist(startingWith: .check(expression, expected: expected))
        default: break
        }
        do {
            let annotation = try inferResolved(expression, expected: expected)
            return checkedOccurrence(expression, annotation: annotation)
        } catch let diagnostic as CompilationDiagnostic {
            throw annotated(diagnostic, at: expression)
        }
    }

    private func annotated(_ diagnostic: CompilationDiagnostic, at expression: IRExpr) -> CompilationDiagnostic {
        let location: String
        switch expression.operation {
        case .boundValue(let id): location = "binder[\(id.ordinal)]"
        case .stateVariable(let id): location = "variable[\(inputs.layout.variables.first { $0.id == id }?.declaration.name ?? String(id.ordinal))]"
        case .tupleAccess(let index): location = "tupleAccess[\(index)]"
        case .operatorApplication(.reference(let id, _), _): location = "operator[\(id.ordinal)]"
        default: location = expression.diagnosticName
        }
        return CompilationDiagnostic(code: diagnostic.code, stage: diagnostic.stage,
            path: diagnostic.path + " <- " + location,
            expected: diagnostic.expected, actual: diagnostic.actual,
            nextSafeAction: diagnostic.nextSafeAction)
    }

    private mutating func checkBoundValue(_ id: BinderID, expected: CompiledValueType) throws -> BoundValueCheck {
        let result: CompiledValueType
        guard let existing = bindings[id] else {
            throw CompiledValueType.diagnostic("binding[\(id.ordinal)]", "no declaration for the binder in this scope")
        }
        // A use-site projection does not replace the binder's chosen native
        // representation. Later raw scalar reads must not erase enum identity.
        if inputs.types.canProjectRead(existing, to: expected) {
            return .checked(.init(type: expected, computationType: existing))
        }
        // A shape-only use, such as Cardinality asking for a set of unknown elements,
        // must not recheck a source whose element representation has already been resolved.
        if !expected.resolved, (try? CompiledValueType.merge(existing, expected)) == existing {
            return .checked(.init(type: existing, computationType: existing))
        }
        if expected != .unknown, existing != expected, let source = argumentSources[id] {
            let refinement = ArgumentRefinement(expression: source.expression, bindings: source.scope.bindings, expected: expected)
            if !activeArgumentRefinements.contains(refinement) {
                return .argument(source, refinement)
            }
            // Recursive construction proofs share the active obligation's
            // provisional type. Its outer invocation still validates every
            // constructor/base branch in the original lexical scope before
            // any successful call annotation can escape.
            bindings[id] = expected
            return .checked(.init(type: expected, computationType: expected))
        }
        if expected != .unknown, existing != expected, let domain = bindingSources[id],
           !activeBindingRefinements.contains(id) {
            return .domain(domain)
        }
        if case .finite(let values) = expected, let domain = bindingDomains[id], domain.isSubset(of: Set(values)) {
            bindings[id] = expected
            return .checked(.init(type: expected, computationType: expected))
        }
        if case .named(let name) = expected,
           let values = bindingDomains[id], let admitted = namedDomains[name],
           values.isSubset(of: admitted), namedRepresentations[name] == existing {
            result = expected
        } else {
            do { result = try CompiledValueType.merge(existing, expected) }
            catch let diagnostic as CompilationDiagnostic where diagnostic.code == .unsupportedTypeParameterOperation {
                throw diagnostic
            } catch {
                let representation: CompiledValueType? = if case .named(let name) = existing { namedRepresentations[name] } else { nil }
                throw CompiledValueType.diagnostic("binding[\(id.ordinal)]", "stored \(existing), requested \(expected); known representation \(String(describing: representation))")
            }
        }
        bindings[id] = result
        let checked = try checkedType(result, expected: expected)
        return .checked(.init(type: checked.type, computationType: result))
    }

    private func tupleLiteralType(_ types: [CompiledValueType], expected: CompiledValueType) throws -> CheckedType {
        if types.isEmpty, case .dictionary = expected {
            return .init(type: expected, computationType: expected, children: [])
        }
        let result: CompiledValueType
        if case .tuple(let hints) = expected, hints.count == types.count {
            result = .tuple(types)
        } else {
            let hint: CompiledValueType = if case .array(let value) = expected { value } else { .unknown }
            if expected == .unknown, !types.isEmpty, types.allSatisfy({ $0 == .unknown }) { result = .tuple(types) }
            else if hint == .unknown, let first = types.first, types.contains(where: { $0 != first }) { result = .tuple(types) }
            else { result = .array(try types.reduce(hint, CompiledValueType.merge)) }
        }
        let checked = try checkedType(result, expected: expected)
        let operands: [CompiledValueType]
        switch checked.computationType {
        case .tuple(let types): operands = types
        case .array(let item): operands = Array(repeating: item, count: types.count)
        default: throw CompiledValueType.diagnostic("tuple", "expected tuple or sequence representation")
        }
        return .init(type: checked.type, computationType: checked.computationType, operandContexts: operands)
    }

    private mutating func bindSequenceElement(_ id: BinderID, type: CompiledValueType, source: IRExpr) {
        bindings[id] = type
        switch source.operation {
        case .value(.tuple(let members)): bindingDomains[id] = Set(members)
        case .tupleLiteral: bindingDomains[id] = literalDomain(.setLiteral(source.children))
        default: bindingDomains.removeValue(forKey: id)
        }
    }

    /// Visit operands in source order and retain ancestry for diagnostics.
    private mutating func checkWorklist(startingWith task: ExpressionCheckTask) throws -> IRExpr {
        // Tasks are appended in reverse execution order.
        var pending = [task]
        var results: [CompiledValueType] = []
        var ancestors: [IRExpr] = []
        var completed: IRExpr?
        var operandFrames: [[Int: IRExpr]] = []
        var structuredFrames: [[IRExpr.OperandRole: IRExpr]] = []
        var suspendedScopes: [TypeChecker] = []
        var checkedCalls: [CheckedCallResult] = []
        // A union tries each interpretation in its own checker scope. Resume the
        // outer worklist after each trial so nested unions use no Swift call frames.
        struct UnionTrial {
            let expression: IRExpr
            let expected: CompiledValueType
            var alternatives: ArraySlice<CompiledValueType>
            let scope: TypeChecker
            let pending: [ExpressionCheckTask]
            let results: [CompiledValueType]
            let ancestors: [IRExpr]
            let frames: [[Int: IRExpr]]
            let structuredFrames: [[IRExpr.OperandRole: IRExpr]]
            let scopes: [TypeChecker]
            let calls: [CheckedCallResult]
            var matches: [(TypeChecker, IRExpr)] = []
        }
        var trials: [UnionTrial] = []
        func restore(_ trial: UnionTrial) {
            pending = trial.pending
            results = trial.results
            ancestors = trial.ancestors
            operandFrames = trial.frames
            structuredFrames = trial.structuredFrames
            suspendedScopes = trial.scopes
            checkedCalls = trial.calls
            completed = nil
        }
        func finish(_ annotation: CheckedType, in scope: inout TypeChecker, refineOperands: Bool = true) throws {
            guard let expression = ancestors.last else {
                throw CompiledValueType.diagnostic("checking", "missing checked occurrence")
            }
            if refineOperands, case .caseExpr(let selection) = expression.operation {
                let before = pending.count
                pending.append(.completeOccurrence(annotation))
                try selection.forEachOperand(reversed: true) { role, source in
                    let operand = IRExpr.OperandRole.selection(role)
                    guard let child = structuredFrames.last?[operand] else {
                        throw CompiledValueType.diagnostic("case", "missing checked arm operand")
                    }
                    let expected: CompiledValueType
                    switch role {
                    case .condition: expected = .bool
                    case .value, .otherwise: expected = annotation.computationType
                    }
                    if child.resultType != expected {
                        pending.append(contentsOf: [.discard, .retainStructuredOperand(operand), .check(source, expected: expected)])
                    }
                }
                if pending.count > before + 1 { return }
                pending.removeLast()
            }
            if let mapped = try expression.mapStructuredOperands({ role, _ in
                guard let child = structuredFrames.last?[role] else {
                    throw CompiledValueType.diagnostic(expression.diagnosticName, "missing checked structured operand")
                }
                return child
            }) {
                _ = ancestors.popLast()
                _ = structuredFrames.popLast()
                completed = scope.checkedOccurrence(mapped, annotation: annotation)
                return
            }
            guard let operands = operandFrames.last else {
                throw CompiledValueType.diagnostic("checking", "missing checked operands")
            }
            let orderedOperands = operands.sorted { $0.key < $1.key }
            let children = orderedOperands.map(\.value)
            if refineOperands, annotation.call == nil, !children.isEmpty {
                guard children.count == annotation.operandContexts.count else {
                    throw CompiledValueType.diagnostic("checking", "missing checked operands")
                }
                let refinements = zip(orderedOperands, annotation.operandContexts).filter { operand, expected in
                    operand.value.resultType != expected
                }
                if !refinements.isEmpty {
                    pending.append(.completeOccurrence(annotation))
                    let sourceOperands = expression.children
                    for (operand, expected) in refinements.reversed() {
                        pending.append(contentsOf: [
                            .discard, .retainOperand(operand.key),
                            .check(sourceOperands[operand.key], expected: expected)
                        ])
                    }
                    return
                }
            }
            _ = ancestors.popLast()
            _ = operandFrames.popLast()
            var checked = annotation
            if !children.isEmpty || annotation.call != nil { checked.children = children }
            completed = scope.checkedOccurrence(expression, annotation: checked)
        }
        func retain(_ role: IRExpr.OperandRole) -> ExpressionCheckTask {
            if case .ordinary(let index) = role { return .retainOperand(index) }
            return .retainStructuredOperand(role)
        }
        func retained(_ role: IRExpr.OperandRole) -> IRExpr? {
            if case .ordinary(let index) = role { return operandFrames.last?[index] }
            return structuredFrames.last?[role]
        }
        let initialArgumentRefinements = activeArgumentRefinements
        let initialBindingRefinements = activeBindingRefinements
        while let task = pending.popLast() {
            do {
                switch task {
                case .check(let expression, let expected):
                    try { () throws in
                    try expression.validateOperandArity()
                    if let alternatives = expected.unionAlternatives {
                        switch expression.operation {
                        case .value, .functionLiteral, .setLiteral, .tupleLiteral, .recordLiteral, .union, .intersection, .setDifference:
                            ancestors.append(expression)
                            operandFrames.append([:])
                            trials.append(UnionTrial(expression: expression, expected: expected,
                                alternatives: alternatives[...], scope: self, pending: pending, results: results,
                                ancestors: ancestors, frames: operandFrames, structuredFrames: structuredFrames,
                                scopes: suspendedScopes, calls: checkedCalls))
                            pending.append(.nextUnionAlternative)
                            return
                        default: break
                        }
                    }
                    switch expression.operation {
                    case .caseExpr:
                        ancestors.append(expression)
                        structuredFrames.append([:])
                        pending.append(.caseOperands(.condition(0), type: expected, expected: expected))
                    case .variantSwitch:
                        // The subject first: its variant gives each arm's payload types.
                        ancestors.append(expression)
                        operandFrames.append([:])
                        pending.append(contentsOf: [
                            .variantArm(index: 1, type: expected, expected: expected),
                            .discard, .retainOperand(0), .check(expression.children[0], expected: .unknown)
                        ])
                    case .recordAccess(_):
                        let source = expression.children[0]

                        ancestors.append(expression)
                        operandFrames.append([:])
                        pending.append(contentsOf: [.recordContext(expected: expected), .discard, .retainOperand(0), .check(source, expected: .unknown)])
                    case .tupleAccess(let index):
                        let source = expression.children[0]
                        ancestors.append(expression)
                        operandFrames.append([:])
                        pending.append(.finishTupleAccess(index: index, expected: expected))
                        let members: [IRExpr]?
                        switch source.operation {
                        case .tupleLiteral: members = source.children
                        case .value(.tuple(let values)): members = values.map(IRExpr.value)
                        default: members = nil
                        }
                        if let members {
                            guard index >= 1, index <= members.count else {
                                throw CompiledValueType.diagnostic("tupleAccess", "index outside tuple literal")
                            }
                            pending.append(.tupleProjectionLiteral(source))
                            for (offset, member) in members.enumerated().reversed() {
                                let hint = offset == index - 1 ? expected : .unknown
                                pending.append(contentsOf: [.discard, .retainOperand(offset), .check(member, expected: hint)])
                            }
                        } else {
                            pending.append(contentsOf: [
                                .tupleProjectionContext(index: index, expected: expected),
                                .discard, .retainOperand(0), .check(source, expected: .unknown)
                            ])
                        }
                    case .tupleDynamicAccess:
                        let source = expression.children[0]
                        let index = expression.children[1]

                        ancestors.append(expression)
                        operandFrames.append([:])
                        pending.append(contentsOf: [
                            .finishSequenceOperation(expected: expected), .discard, .retainOperand(0),
                            .sequenceContext(element: expected, source: source), .check(source, expected: .unknown),
                            .discard, .retainOperand(1), .check(index, expected: .int)
                        ])
                    case .tupleRemoving, .tuplePrefix:
                        let source = expression.children[0]
                        let index = expression.children[1]

                        ancestors.append(expression)
                        operandFrames.append([:])
                        let hint = if case .array(let element) = expected { element } else { CompiledValueType.unknown }
                        pending.append(contentsOf: [
                            .finishSequenceOperation(expected: expected), .discard, .retainOperand(1), .check(index, expected: .int),
                            .discard, .retainOperand(0), .sequenceContext(element: hint, source: source), .check(source, expected: .unknown)
                        ])
                    case .tupleReplacing, .tupleSwapping:
                        let source = expression.children[0]
                        let index = expression.children[1]
                        let last = expression.children[2]

                        ancestors.append(expression)
                        operandFrames.append([:])
                        let hint = if case .array(let element) = expected { element } else { CompiledValueType.unknown }
                        pending.append(.finishSequenceOperation(expected: expected))
                        // A replacement has the element type of the checked sequence. A second swap index is an integer.
                        if case .tupleReplacing = expression.operation {
                            pending.append(.sequenceReplacement(last))
                        } else {
                            pending.append(contentsOf: [.discard, .retainOperand(2), .check(last, expected: .int)])
                        }
                        pending.append(contentsOf: [
                            .discard, .retainOperand(1), .check(index, expected: .int),
                            .discard, .retainOperand(0), .sequenceContext(element: hint, source: source), .check(source, expected: .unknown)
                        ])
                    case .tupleLength, .tupleHead, .tupleTail:
                        let source = expression.children[0]

                        ancestors.append(expression)
                        operandFrames.append([:])
                        let hint: CompiledValueType
                        switch expression.operation {
                        case .tupleHead: hint = expected
                        case .tupleTail: hint = if case .array(let element) = expected { element } else { .unknown }
                        default: hint = .unknown
                        }
                        pending.append(contentsOf: [
                            .finishSequenceOperation(expected: expected), .discard, .retainOperand(0),
                            .sequenceContext(element: hint, source: source), .check(source, expected: .unknown)
                        ])
                    case .except:
                        let source = expression.children[0]

                        ancestors.append(expression)
                        operandFrames.append([:])
                        pending.append(contentsOf: [.updateKey(expected: expected), .discard, .retainOperand(0), .check(source, expected: expected)])
                    case .recordLiteral(let declarations):
                        let record = zip(declarations, expression.children).map { CompiledRecordEntry(name: $0, value: $1) }
                        if case .named(let name) = expression.resultType, let variant = enums.variants[name] {
                            // A case of an enum with payloads: the tag names the case, the other fields its payload.
                            guard case .value(.string(let tag)) = expression.children.first?.operation,
                                  let declared = variant.variantCase(tagged: tag),
                                  declarations == declared.recordFieldNames else {
                                throw CompiledValueType.diagnostic("variant.\(name)", "a case of \(name) is a tagged record of its declared case")
                            }
                            _ = try CompiledValueType.merge(expression.resultType, expected)
                            ancestors.append(expression)
                            operandFrames.append([:])
                            pending.append(contentsOf: [.finishRecord(expected: expression.resultType),
                                .recordFields(record[...], expected: .record(Self.variantFields(declared)))])
                            break
                        }
                        let context: CompiledValueType
                        if case .nominalRecord = expression.resultType {
                            context = try CompiledValueType.merge(expression.resultType, expected)
                        } else {
                            if case .nominalRecord = expected {
                                throw CompiledValueType.diagnostic("record", "an anonymous record cannot replace the Swift constructor for \(expected.swiftType)")
                            }
                            context = expected
                        }
                        ancestors.append(expression)
                        operandFrames.append([:])
                        pending.append(contentsOf: [.finishRecord(expected: context), .recordFields(record[...], expected: context)])
                    case .assertView(let shape):
                        ancestors.append(expression)
                        operandFrames.append([:])
                        let asserted = try inputs.types.resolve(shape)
                        let value = expression.children[0]
                        let hint: CompiledValueType
                        if case .tupleLiteral = value.operation {
                            hint = try inputs.types.declaredView(shape, in: expected) ?? asserted
                        } else if case .set(.finite) = shape, let members = value.literalSetValue,
                                  shape.accepts(.set(members)) {
                            hint = asserted
                        } else {
                            hint = .unknown
                        }
                        pending.append(contentsOf: [
                            .finishAssertView(shape, expected: expected),
                            .discard, .retainOperand(0), .check(value, expected: hint)
                        ])
                    case .tupleLiteral:
                        let children = expression.children
                        let contexts: [CompiledValueType]
                        if case .tuple(let hints) = expected, hints.count == children.count {
                            contexts = hints
                        } else {
                            let hint: CompiledValueType = if case .array(let item) = expected { item } else { .unknown }
                            contexts = Array(repeating: hint, count: children.count)
                        }
                        ancestors.append(expression)
                        operandFrames.append([:])
                        pending.append(.finishTuple(expected: expected))
                        for (index, child) in children.enumerated().reversed() {
                            pending.append(contentsOf: [.discard, .retainOperand(index), .check(child, expected: contexts[index])])
                        }
                    case .tupleAppend, .tupleConcatenate:
                        let sequence = expression.children[0]
                        let value = expression.children[1]

                        ancestors.append(expression)
                        operandFrames.append([:])
                        let element = if case .array(let element) = expected { element } else { CompiledValueType.unknown }
                        pending.append(contentsOf: [
                            .sequenceValue(value, expected: expected), .retainOperand(0),
                            .sequenceContext(element: element, source: sequence), .check(sequence, expected: .unknown)
                        ])
                    case .operatorApplication(let operation, let arguments):
                        ancestors.append(expression)
                        operandFrames.append([:])
                        pending.append(.call(expression, operation, arguments, expected: expected))
                    case .operatorReference(let id):
                        // A nullary operator named in value position, such as a local of a LET, is a call without arguments.
                        ancestors.append(expression)
                        operandFrames.append([:])
                        pending.append(.call(expression, .reference(id, arity: 0), [], expected: expected))
                    case .functionApply where expression.children[0].referencedOperator != nil:
                let id = expression.children[0].referencedOperator!
                let argument = expression.children[1]
                        ancestors.append(expression)
                        operandFrames.append([:])
                        pending.append(.call(expression, .reference(id, arity: 1), [.value(argument)], expected: expected))
                    case .functionApply:
                        let source = expression.children[0]

                        ancestors.append(expression)
                        operandFrames.append([:])
                        pending.append(contentsOf: [.applicationKey(expected: expected), .discard, .retainOperand(0), .check(source, expected: .unknown)])
                    case .setLiteral:
                        let elements = expression.children

                        ancestors.append(expression)
                        operandFrames.append([:])
                        let hint: CompiledValueType
                        if elements.isEmpty, case .set(let item) = expression.resultType, item.resolved {
                            hint = item
                        } else if case .set(let item) = expected {
                            hint = item
                        } else {
                            hint = .unknown
                        }
                        pending.append(contentsOf: [
                            .finish(expected: expected),
                            .setElements(elements[...], element: hint),
                        ])
                    case .boundValue(let id):
                        do {
                            pending.append(.boundValue(id, try checkBoundValue(id, expected: expected), expected: expected))
                        } catch let diagnostic as CompilationDiagnostic {
                            throw annotated(diagnostic, at: expression)
                        }
                    case .add, .subtract, .multiply, .divide, .integerDivide, .modulo, .swiftQuotient, .swiftRemainder, .lessThan,
                         .lessOrEqual, .greaterThan, .greaterOrEqual, .integerRange:
                        let lhs = expression.children[0]
                        let rhs = expression.children[1]

                        let result: CompiledValueType = switch expression.operation {
                        case .lessThan, .lessOrEqual, .greaterThan, .greaterOrEqual: .bool
                        case .integerRange: .set(.int)
                        default: .int
                        }
                        ancestors.append(expression)
                        operandFrames.append([:])
                        pending.append(contentsOf: [
                            .finish(expected: expected), .result(result),
                            .discard, .retainOperand(1), .check(rhs, expected: .int),
                            .discard, .retainOperand(0), .check(lhs, expected: .int),
                        ])
                    case .negate:
                        let operand = expression.children[0]

                        ancestors.append(expression)
                        operandFrames.append([:])
                        pending.append(contentsOf: [
                            .finish(expected: expected), .result(.int),
                            .discard, .retainOperand(0), .check(operand, expected: .int),
                        ])
                    case .in:
                        ancestors.append(expression)
                        operandFrames.append([:])
                        pending.append(contentsOf: [
                            .membership(expected: expected),
                            .retainOperand(0), .check(expression.children[0], expected: .unknown),
                            .retainOperand(1), .check(expression.children[1], expected: .set(.unknown)),
                        ])
                    case .equal, .notEqual, .subset:
                        let lhs = expression.children[0]
                        let rhs = expression.children[1]

                        ancestors.append(expression)
                        operandFrames.append([:])
                        if case .subset = expression.operation { pending.append(.subset(expected: expected)) }
                        else { pending.append(.comparison(expected: expected)) }
                        pending.append(contentsOf: [
                            .reconcile(lhs, rhs, expected: .unknown),
                            .retainOperand(1), .check(rhs, expected: .unknown),
                            .retainOperand(0), .check(lhs, expected: .unknown),
                        ])
                    case .union, .intersection, .setDifference:
                        let lhs = expression.children[0]
                        let rhs = expression.children[1]

                        ancestors.append(expression)
                        operandFrames.append([:])
                        pending.append(contentsOf: [
                            .finish(expected: expected),
                            .setOperands(lhs, rhs, expected: expected),
                            .reconcile(lhs, rhs, expected: .unknown),
                            .retainOperand(1), .check(rhs, expected: .unknown),
                            .retainOperand(0), .check(lhs, expected: .unknown),
                        ])
                    case .ifThenElse:
                        let condition = expression.children[0]
                        let yes = expression.children[1]
                        let no = expression.children[2]

                        ancestors.append(expression)
                        operandFrames.append([:])
                        pending.append(contentsOf: [
                            .finish(expected: expected),
                            .reconcile(yes, no, expected: expected),
                            .retainOperand(2), .check(no, expected: expected),
                            .retainOperand(1), .check(yes, expected: expected),
                            .discard,
                            .retainOperand(0), .check(condition, expected: .bool),
                        ])
                    case .and, .or:
                        let lhs = expression.children[0]
                        let rhs = expression.children[1]

                        ancestors.append(expression)
                        operandFrames.append([:])
                        pending.append(contentsOf: [
                            .finish(expected: expected),
                            .result(.bool),
                            .discard,
                            .retainOperand(1), .check(rhs, expected: .bool),
                            .discard,
                            .retainOperand(0), .check(lhs, expected: .bool),
                        ])
                    case .nextState, .stutteringStep, .setCheckingRegister, .printReturning, .printT:
                        let contexts: [CompiledValueType]
                        let returnsBool: Bool
                        switch expression.operation {
                        case .setCheckingRegister(let id):
                            guard let type = inputs.checkingRegisterTypes[id] else {
                                throw CompiledValueType.diagnostic("setCheckingRegister", "register has no declared type")
                            }
                            contexts = [type]
                            returnsBool = true
                        case .stutteringStep: contexts = [.unknown, .bool]; returnsBool = true
                        case .printT: contexts = [.unknown]; returnsBool = true
                        case .printReturning: contexts = [.unknown, expected]; returnsBool = false
                        default: contexts = [expected]; returnsBool = false
                        }
                        ancestors.append(expression)
                        operandFrames.append([:])
                        pending.append(.finishCheckedOperands(expected: expected))
                        if returnsBool { pending.append(.result(.bool)) }
                        for index in contexts.indices.reversed() {
                            if returnsBool || index != contexts.count - 1 { pending.append(.discard) }
                            pending.append(.retainOperand(index))
                            pending.append(.check(expression.children[index], expected: contexts[index]))
                        }
                    case .not:
                        let operand = expression.children[0]

                        ancestors.append(expression)
                        operandFrames.append([:])
                        pending.append(contentsOf: [
                            .finish(expected: expected),
                            .result(.bool),
                            .discard,
                            .retainOperand(0), .check(operand, expected: .bool),
                        ])
                    case .letValue(let id, _):
                        let value = expression.children[0]
                        let body = expression.children[1]

                        ancestors.append(expression)
                        operandFrames.append([:])
                        let outer = SavedValueBinding(id: id, type: bindings[id],
                            source: bindingSources[id], domain: bindingDomains[id])
                        bindingSources[id] = .setLiteral([value])
                        bindingDomains[id] = literalValues(value)
                        pending.append(contentsOf: [
                            .restoreValueBinding(outer),
                            .finish(expected: expected),
                            .retainOperand(1), .letBody(id, body, expected: expected),
                            .bind(id),
                            .retainOperand(0), .check(value, expected: bindings[id] ?? .unknown),
                        ])
                    case .letIn(let ids):
                        let body = expression.children[0]

                        ancestors.append(expression)
                        operandFrames.append([:])
                        for id in ids {
                            let captures = inputs.semantics.operators.dependencies[id]?.bindings ?? []
                            localCaptures[id] = bindings.filter { captures.contains($0.key) }
                        }
                        pending.append(contentsOf: [
                            .finish(expected: expected),
                            .retainOperand(0), .check(body, expected: expected),
                        ])
                    case .functionLiteral(let id):
                        let domain = expression.children[0]
                        let body = expression.children[1]

                        ancestors.append(expression)
                        operandFrames.append([:])
                        bindingSources[id] = domain
                        bindingDomains[id] = literalDomain(domain)
                        let hints: (key: CompiledValueType, value: CompiledValueType)
                        if case .dictionary(let key, let value) = expected { hints = (key, value) }
                        else { hints = (.unknown, .unknown) }
                        pending.append(contentsOf: [
                            .finish(expected: expected),
                            .dictionary,
                            .retainOperand(1), .check(body, expected: hints.value),
                            .bindDomain(id, retainElement: true),
                            .retainOperand(0), .check(domain, expected: .set(hints.key)),
                        ])
                    case .domain:
                        ancestors.append(expression)
                        operandFrames.append([:])
                        pending.append(contentsOf: [.finishUnaryCollection(expected: expected), .refineDomainKey(expected: expected),
                            .retainOperand(0), .check(expression.children[0], expected: .unknown)])
                    case .cardinality, .powerSet, .sequenceSet, .unionAll, .sequenceFromSet, .sequenceFromFunction:
                        let domain = expression.children[0]

                        ancestors.append(expression)
                        operandFrames.append([:])
                        let hint: CompiledValueType
                        switch expression.operation {
                        case .powerSet:
                            hint = if case .set(let item) = expected { item } else { .set(.unknown) }
                        case .sequenceSet:
                            hint = if case .set(.array(let item)) = expected { .set(item) } else { .set(.unknown) }
                        case .unionAll:
                            hint = .set(expected == .unknown ? .set(.unknown) : expected)
                        case .sequenceFromFunction:
                            hint = if case .array(let item) = expected { .dictionary(.int, item) } else { .dictionary(.int, .unknown) }
                        case .sequenceFromSet:
                            hint = if case .array(let item) = expected { .set(item) } else { .set(.unknown) }
                        default: hint = .set(.unknown)
                        }
                        pending.append(contentsOf: [.finishUnaryCollection(expected: expected), .retainOperand(0), .check(domain, expected: hint)])
                    case .functionSet:
                        let domain = expression.children[0]
                        let range = expression.children[1]

                        ancestors.append(expression)
                        operandFrames.append([:])
                        let candidate: CompiledValueType = if case .set(let item) = expected { item } else { .unknown }
                        let hint: CompiledValueType = candidate == .unknown ? .dictionary(.unknown, .unknown) : candidate
                        guard case .dictionary(let key, let value) = hint else {
                            throw CompiledValueType.diagnostic("functionSet", "expected set of dictionaries")
                        }
                        pending.append(contentsOf: [
                            .finishFunctionSet(expected: expected),
                            .retainOperand(1), .check(range, expected: .set(value)),
                            .retainOperand(0), .check(domain, expected: .set(key)),
                        ])
                    case .sequenceSelect(let binder):
                        let source = expression.children[0]
                        let selection = SequenceBodyCheck.selection(member: binder, sequence: source, predicate: expression.children[1])
                        ancestors.append(expression)
                        operandFrames.append([:])
                        pending.append(contentsOf: [
                            .sequenceBodyContext(selection, expected: expected),
                            .sequenceContext(element: .unknown, source: source), .check(source, expected: .unknown),
                        ])
                    case .foldFunction(let fold):
                        ancestors.append(expression)
                        structuredFrames.append([:])
                        pending.append(contentsOf: [
                            .sequenceBodyContext(.fold(fold), expected: expected),
                            .sequenceContext(element: .unknown, source: fold.sequence), .check(fold.sequence, expected: .unknown),
                            .bind(fold.accumulator), .retainStructuredOperand(.fold(.initial)), .check(fold.initial, expected: expected)
                        ])
                    case .setSum:
                        ancestors.append(expression)
                        operandFrames.append([:])
                        pending.append(contentsOf: [.domainArgument(isFunction: true, expected: expected),
                            .retainOperand(1), .check(expression.children[1], expected: .set(.unknown))])
                    case .enabledAction(let id):
                        guard inputs.semantics.behavior.actions.indices.contains(id.ordinal) else {
                            throw CompiledValueType.diagnostic("isEnabled", "no action declaration for identity \(id.ordinal)")
                        }
                        ancestors.append(expression)
                        operandFrames.append([:])
                        if expression.children.isEmpty {
                            pending.append(contentsOf: [.finishCheckedOperands(expected: expected), .result(.bool)])
                        } else {
                            let parameters = inputs.semantics.behavior.actions[id.ordinal].bindings
                            guard parameters.count == 1, let parameter = parameters.first else {
                                throw CompiledValueType.diagnostic("isEnabled(for:)", "expected a step with one action parameter")
                            }
                            pending.append(contentsOf: [.domainArgument(isFunction: false, expected: expected),
                                .check(parameter.domain, expected: .set(bindings[parameter.binder] ?? .unknown))])
                        }
                    case .randomSubset:
                        ancestors.append(expression)
                        operandFrames.append([:])
                        pending.append(contentsOf: [
                            .finishRandomSubset(expected: expected),
                            .retainOperand(1), .check(expression.children[1], expected: expected == .unknown ? .set(.unknown) : expected),
                            .retainOperand(0), .check(expression.children[0], expected: .int),
                        ])
                    case .randomElement:
                        ancestors.append(expression)
                        operandFrames.append([:])
                        pending.append(contentsOf: [
                            .finishRandomElement(expected: expected),
                            .retainOperand(0), .check(expression.children[0], expected: .set(expected)),
                        ])
                    case .setFilter(let id), .choose(let id):
                        let domain = expression.children[0]
                        let predicate = expression.children[1]

                        ancestors.append(expression)
                        operandFrames.append([:])
                        bindingSources[id] = domain
                        bindingDomains[id] = literalDomain(domain)
                        let choosing: Bool = if case .choose = expression.operation { true } else { false }
                        let hint: CompiledValueType = choosing ? .set(expected) : (expected == .unknown ? .set(.unknown) : expected)
                        pending.append(contentsOf: [
                            .finishSetPredicate(choosing: choosing),
                            .refineDomain(domain, id),
                            .discard, .retainOperand(1), .check(predicate, expected: .bool),
                            .bindDomain(id, retainElement: false),
                            .retainOperand(0), .check(domain, expected: hint),
                        ])
                    case .setMap(let id):
                        let body = expression.children[0]
                        let domain = expression.children[1]

                        ancestors.append(expression)
                        operandFrames.append([:])
                        bindingSources[id] = domain
                        bindingDomains[id] = literalDomain(domain)
                        let hint: CompiledValueType = if case .set(let item) = expected { item } else { .unknown }
                        pending.append(contentsOf: [
                            .finish(expected: expected),
                            .set,
                            .retainOperand(0), .check(body, expected: hint),
                            .bindDomain(id, retainElement: false),
                            .retainOperand(1), .check(domain, expected: .set(.unknown)),
                        ])
                    case .forAll(let id), .exists(let id):
                        let domain = expression.children[0]
                        let body = expression.children[1]

                        ancestors.append(expression)
                        operandFrames.append([:])
                        bindingSources[id] = domain
                        bindingDomains[id] = literalDomain(domain)
                        pending.append(contentsOf: [
                            .finish(expected: expected),
                            .result(.bool),
                            .discard,
                            .retainOperand(1), .check(body, expected: .bool),
                            .bindDomain(id, retainElement: false),
                            .retainOperand(0), .check(domain, expected: .set(.unknown)),
                        ])
                    default:
                        let checked = try checkOperand(expression, expected: expected)
                        results.append(checked.resultType)
                        completed = checked
                    }
                    }()
                case .nextUnionAlternative:
                    try { () throws in
                    var trial = trials.removeLast()
                    if let alternative = trial.alternatives.popFirst() {
                        self = trial.scope
                        trials.append(trial)
                        pending.append(contentsOf: [.acceptUnionAlternative, .check(trial.expression, expected: alternative)])
                    } else {
                        guard trial.matches.count == 1, let (scope, match) = trial.matches.first else {
                            throw CompiledValueType.diagnostic("union", "expression must belong to exactly one declared union alternative")
                        }
                        self = scope
                        results.append(trial.expected)
                        try finish(.init(type: trial.expected, computationType: match.computationType,
                                         children: match.computation.children), in: &self)
                    }
                    }()
                case .acceptUnionAlternative:
                    try { () throws in
                    guard let completed else { throw CompiledValueType.diagnostic("checking", "missing checked union alternative") }
                    trials[trials.count - 1].matches.append((self, completed))
                    restore(trials[trials.count - 1])
                    self = trials[trials.count - 1].scope
                    pending.append(.nextUnionAlternative)
                    }()
                case .call(let expression, let operation, let arguments, let expected):
                    try { () throws in
                    let target = boundOperators[operation.declarationID]?.operation ?? operation
                    guard let definition = inputs.semantics.operators[target.declarationID],
                          definition.parameters.count == arguments.count else {
                        throw CompiledValueType.diagnostic("operator", "unknown operator or argument count mismatch")
                    }
                    pending.append(.enterCall(expression, operation, arguments, expected: expected))
                    for (index, pair) in zip(definition.parameters, arguments).enumerated().reversed() {
                        switch pair.1 {
                        case .value(let value):
                            let context = pair.0.valueBinder.flatMap { inputs.bindingTypes[$0] } ?? .unknown
                            pending.append(contentsOf: [.retainOperand(index), .check(value, expected: context)])
                        case .operator: pending.append(.result(.unknown))
                        }
                    }
                    }()
                case .enterCall(let expression, let requested, let arguments, let expected):
                    try { () throws in
                    guard results.count >= arguments.count else {
                        throw CompiledValueType.diagnostic("checking", "missing checked call arguments")
                    }
                    let types = Array(results.suffix(arguments.count))
                    results.removeLast(arguments.count)
                    let argumentsWithSources = captureCallArguments(arguments, types: types)
                    let callbackID: OperatorID?
                    if case .reference(let id, _) = requested, boundOperators[id] != nil { callbackID = id }
                    else { callbackID = nil }
                    let callback = callbackID.flatMap { boundOperators[$0] }
                    let operation = callback?.operation ?? requested
                    let call = PendingCallCheck(expression: expression, operation: operation,
                        arguments: arguments, checkedArguments: argumentsWithSources,
                        callbackID: callbackID, expected: expected)
                    var callee = callback?.scope ?? self
                    callee.activeOperators = activeOperators
                    callee.activeArgumentRefinements = activeArgumentRefinements
                    callee.specializationResults.merge(specializationResults) { _, current in current }
                    suspendedScopes.append(self)
                    self = callee
                    pending.append(.leaveCall(call))
                    switch try prepareOperator(operation, arguments: argumentsWithSources, expected: expected) {
                    case .recursive(let resolved):
                        checkedCalls.append(resolved)
                    case .body(let operation):
                        pending.append(contentsOf: [.finishOperator(operation), .check(operation.body, expected: operation.context)])
                        if let domain = operation.domain, let binder = operation.parameters.first {
                            pending.append(contentsOf: [
                                .bindDomain(binder, retainElement: false),
                                .check(domain, expected: .set(bindings[binder] ?? .unknown)),
                            ])
                        }
                    }
                    }()
                case .finishOperator(var operation):
                    try { () throws in
                    guard let result = results.popLast(), let body = completed else {
                        throw CompiledValueType.diagnostic("checking", "missing checked operator body")
                    }
                    let inferred = try Self.operandContext(operation.context, result)
                    specializationResults[operation.specialization] = inferred
                    let inputTypes = operation.inputTypes
                    let refinedInputs = Dictionary(uniqueKeysWithValues: inputTypes.map { binder, type in
                        (binder, bindings[binder] ?? type)
                    })
                    // A concrete representation can still change through contextual typing.
                    // Recheck only this operator when its parameters, captures, or result change.
                    if inferred != operation.context || refinedInputs != inputTypes {
                        operation.context = inferred
                        operation.inputTypes = refinedInputs
                        pending.append(contentsOf: [.finishOperator(operation), .check(operation.body, expected: inferred)])
                        return
                    }
                    pending.append(.completeOperator(operation, body: body, result: result))
                    if let domain = operation.domain, let parameter = operation.parameters.first {
                        pending.append(contentsOf: [
                            .discard,
                            .check(.init(operation: .in, children: [.boundValue(parameter), domain]), expected: .bool)
                        ])
                    }
                    }()
                case .completeOperator(let operation, let body, let result):
                    try { () throws in
                    let domainGuard = operation.domain != nil && !operation.parameters.isEmpty ? completed : nil
                    activeOperators.remove(operation.specialization)
                    checkedCalls.append(.init(specialization: operation.specialization, parameters: operation.parameters,
                        implementation: .checked(body: body, domainGuard: domainGuard), result: result, bindings: bindings, boundOperators: boundOperators,
                        callbackUses: callbackUses, callbackArguments: operation.callbackArguments))
                    }()
                case .leaveCall(let call):
                    try { () throws in
                    guard let resolved = checkedCalls.popLast(), var caller = suspendedScopes.popLast() else {
                        throw CompiledValueType.diagnostic("checking", "missing checked call or caller context")
                    }
                    caller.specializationResults.merge(specializationResults) { _, current in current }
                    caller.variables = variables
                    self = caller
                    if let callbackID = call.callbackID { recordCallback(callbackID, call: resolved) }
                    pending.append(contentsOf: [
                        .completeCall(call.expression, resolved.call, expected: call.expected),
                        .refineCallCaptures(call.operation, resolved),
                    ])
                    let values = zip(call.arguments, call.checkedArguments).enumerated().compactMap { index, pair -> (Int, IRExpr, CompiledValueType)? in
                        let (argument, checked) = pair
                        guard case .value(let value) = argument, case .value(let type, _, _) = checked else { return nil }
                        return (index, value, type)
                    }
                    for (argument, refined) in zip(values, resolved.call.parameters.map(\.type)).reversed() {
                        if argument.2 != refined {
                            pending.append(contentsOf: [.discard, .retainOperand(argument.0), .check(argument.1, expected: refined)])
                        }
                    }
                    }()
                case .refineCallCaptures(let operation, let resolved):
                    try { () throws in
                    var checks: [ExpressionCheckTask] = []
                    if case .reference(let id, _) = operation, let captures = localCaptures[id] {
                        checks.append(contentsOf: capturedValueChecks(captures, using: resolved.refinedBindings))
                    }
                    for (parameter, uses) in resolved.callbackUses {
                        guard resolved.call.callbackArguments[parameter] != nil,
                              let binding = resolved.boundOperators[parameter],
                              binding.forwardedFrom == nil else { continue }
                        let parameters: Set<BinderID>
                        if case .lambda(let id, _) = binding.operation,
                           let declaration = inputs.semantics.operators[id] {
                            parameters = Set(declaration.parameters.compactMap(\.valueBinder))
                        }
                        else { parameters = [] }
                        let captures = binding.scope.bindings.filter { !parameters.contains($0.key) }
                        for use in uses { checks.append(contentsOf: capturedValueChecks(captures, using: use.refinedBindings)) }
                    }
                    pending.append(.forwardCallbacks(resolved))
                    pending.append(contentsOf: checks.reversed())
                    }()
                case .refineCapture(let binder, let original, let refined):
                    try { () throws in
                    if bindings[binder] == original {
                        pending.append(contentsOf: [.discard, .check(.boundValue(binder), expected: refined)])
                    }
                    }()
                case .forwardCallbacks(let resolved):
                    try { () throws in
                    for (parameter, uses) in resolved.callbackUses {
                        if resolved.call.callbackArguments[parameter] == nil, boundOperators[parameter] != nil {
                            for use in uses { recordCallback(parameter, call: use) }
                        } else if let origin = resolved.boundOperators[parameter]?.forwardedFrom {
                            for use in uses { recordCallback(origin, call: use) }
                        }
                    }
                    }()
                case .completeCall(let expression, let call, let expected):
                    try { () throws in
                    let checked: CheckedType
                    if case .functionApply = expression.operation {
                        checked = .init(type: call.result, computationType: call.result, call: call)
                    } else {
                        let result = try checkedType(call.result, expected: expected)
                        checked = .init(type: result.type, computationType: result.computationType,
                            operandContexts: result.operandContexts, call: call)
                    }
                    results.append(checked.type)
                    try finish(checked, in: &self)
                    }()
                case .finishArgument(let id, let refinement):
                    try { () throws in
                    guard let refined = results.popLast(), var caller = suspendedScopes.popLast() else {
                        throw CompiledValueType.diagnostic("checking", "missing suspended argument context")
                    }
                    caller.specializationResults.merge(specializationResults) { _, current in current }
                    caller.bindings[id] = refined
                    caller.activeArgumentRefinements.remove(refinement)
                    self = caller
                    results.append(refined)
                    try finish(.init(type: refined, computationType: refined), in: &self)
                    }()
                case .finishBindingDomain(let id):
                    try { () throws in
                    guard let domain = results.popLast() else {
                        throw CompiledValueType.diagnostic("checking", "missing refined binding domain")
                    }
                    let refined = try element(domain)
                    bindings[id] = refined
                    activeBindingRefinements.remove(id)
                    results.append(refined)
                    try finish(.init(type: refined, computationType: refined), in: &self)
                    }()
                case .bind(let id):
                    try { () throws in
                    guard let type = results.popLast() else {
                        throw CompiledValueType.diagnostic("checking", "missing checked binding type")
                    }
                    bindings[id] = type
                    }()
                case .bindDomain(let id, let retainElement):
                    try { () throws in
                    guard let domain = results.popLast() else {
                        throw CompiledValueType.diagnostic("checking", "missing checked binding domain")
                    }
                    let item = try element(domain)
                    bindings[id] = item
                    if retainElement { results.append(item) }
                    }()
                case .refineDomainKey(let expected):
                    try { () throws in
                    if case .set(let element) = expected, case .dictionary(let key, let value)? = results.last,
                       let operand = ancestors.last?.children[0] {
                        let context = try projectionStorageType(key, expected: element)
                        if context != key {
                            results.removeLast()
                            pending.append(contentsOf: [.retainOperand(0), .check(operand, expected: .dictionary(context, value))])
                        }
                    }
                    }()
                case .finishUnaryCollection(let expected):
                    try { () throws in
                    guard let source = results.popLast(), let expression = ancestors.last else {
                        throw CompiledValueType.diagnostic("checking", "missing checked collection operand")
                    }
                    let result: CompiledValueType
                    switch expression.operation {
                    case .domain:
                        switch source {
                        case .dictionary(let key, _): result = .set(key)
                        case .array, .tuple: result = .set(.int)
                        case .record, .nominalRecord: result = .set(.string)
                        case _ where source.hasRecordDomain:
                            result = .set(.string)
                        case .unknown: result = .set(.unknown)
                        default: throw CompiledValueType.diagnostic("domain", "unsupported domain shape")
                        }
                    case .sequenceFromFunction:
                        guard case .dictionary(.int, let value) = source else {
                            throw CompiledValueType.diagnostic("sequence", "expected integer-indexed function")
                        }
                        result = .array(value)
                    case .cardinality: result = .int
                    case .powerSet: result = .set(source)
                    case .sequenceSet: result = .set(.array(try element(source)))
                    case .unionAll: result = try element(source)
                    case .sequenceFromSet:
                        let member = try element(source)
                        if member.typeParameter != nil {
                            throw CompiledValueType.orderDependentDiagnostic("a sequence of the members", over: member)
                        }
                        result = .array(member)
                    default: throw CompiledValueType.diagnostic("checking", "unexpected collection operation")
                    }
                    let checked = try checkedType(result, expected: expected, operandContexts: [source])
                    results.append(checked.type)
                    try finish(checked, in: &self)
                    }()
                case .finishFunctionSet(let expected):
                    try { () throws in
                    guard let range = results.popLast(), let domain = results.popLast() else {
                        throw CompiledValueType.diagnostic("checking", "missing checked function-set operands")
                    }
                    let result = CompiledValueType.set(.dictionary(try element(domain), try element(range)))
                    let checked = try checkedType(result, expected: expected, operandContexts: [domain, range])
                    results.append(checked.type)
                    try finish(checked, in: &self)
                    }()
                case .finishRandomSubset(let expected):
                    try { () throws in
                    guard let domain = results.popLast(), let count = results.popLast() else {
                        throw CompiledValueType.diagnostic("checking", "missing checked random-subset operands")
                    }
                    guard case .set(let member) = domain else {
                        throw CompiledValueType.diagnostic("RandomSubset", "expected a set domain")
                    }
                    if member.typeParameter != nil {
                        throw CompiledValueType.orderDependentDiagnostic("RandomSubset", over: member)
                    }
                    let checked = try checkedType(domain, expected: expected, operandContexts: [count, domain])
                    results.append(checked.type)
                    try finish(checked, in: &self)
                    }()
                case .finishRandomElement(let expected):
                    try { () throws in
                    guard let domain = results.popLast(), case .set(let element) = domain else {
                        throw CompiledValueType.diagnostic("RandomElement", "expected a set domain")
                    }
                    if element.typeParameter != nil {
                        throw CompiledValueType.orderDependentDiagnostic("RandomElement", over: element)
                    }
                    let checked = try checkedType(element, expected: expected, operandContexts: [domain])
                    results.append(checked.type)
                    try finish(checked, in: &self)
                    }()
                case .refineDomain(let domain, let id):
                    try { () throws in
                    pending.append(contentsOf: [.retainOperand(0), .check(domain, expected: .set(bindings[id] ?? .unknown))])
                    }()
                case .finishSetPredicate(let choosing):
                    try { () throws in
                    guard let domain = results.popLast() else {
                        throw CompiledValueType.diagnostic("checking", "missing checked predicate domain")
                    }
                    let result = choosing ? try element(domain) : domain
                    if choosing, result.typeParameter != nil {
                        throw CompiledValueType.orderDependentDiagnostic("CHOOSE", over: result)
                    }
                    // Preserve nominal refinements established by the predicate.
                    results.append(result)
                    try finish(.init(type: result, computationType: result, operandContexts: [domain, .bool]), in: &self)
                    }()
                case .set:
                    try { () throws in
                    guard let item = results.popLast() else {
                        throw CompiledValueType.diagnostic("checking", "missing checked set element")
                    }
                    results.append(.set(item))
                    }()
                case .setElements(var remaining, let element):
                    try { () throws in
                    if let next = remaining.popFirst() {
                        pending.append(contentsOf: [
                            .mergeSetElement(remaining, previous: element),
                            .retainOperand(remaining.startIndex - 1), .check(next, expected: element),
                        ])
                    } else {
                        results.append(.set(element))
                    }
                    }()
                case .mergeSetElement(let remaining, let previous):
                    try { () throws in
                    guard let item = results.popLast() else {
                        throw CompiledValueType.diagnostic("checking", "missing checked set member")
                    }
                    let element = try CompiledValueType.merge(previous, item)
                    pending.append(.setElements(remaining, element: element))
                    }()
                case .dictionary:
                    try { () throws in
                    guard let value = results.popLast(), let key = results.popLast() else {
                        throw CompiledValueType.diagnostic("checking", "missing checked function operands")
                    }
                    results.append(.dictionary(key, value))
                    }()
                case .reconcile(let yes, let no, let expected):
                    try { () throws in
                    guard let right = results.popLast(), let left = results.popLast() else {
                        throw CompiledValueType.diagnostic("checking", "missing checked branch types")
                    }
                    func admitsEmptyFunctionContext(_ expression: IRExpr, _ type: CompiledValueType) -> Bool {
                        var expressions = [(expression, type)]
                        var values: [(CompiledValue, CompiledValueType)] = []
                        while let (expression, type) = expressions.popLast() {
                            switch (expression.operation, type) {
                            case (.tupleLiteral, .dictionary):
                                guard expression.children.isEmpty else { return false }
                            case (.setLiteral, .set(let element)):
                                expressions.append(contentsOf: expression.children.map { ($0, element) })
                            case (.value(let value), _): values.append((value, type))
                            default: return false
                            }
                        }
                        while let (value, type) = values.popLast() {
                            switch (value, type) {
                            case (.tuple(let members), .dictionary):
                                guard members.isEmpty else { return false }
                            case (.set(let members), .set(let element)):
                                values.append(contentsOf: members.map { ($0, element) })
                            default: return false
                            }
                        }
                        return true
                    }
                    let context: CompiledValueType
                    if admitsEmptyFunctionContext(no, left) { context = left }
                    else if admitsEmptyFunctionContext(yes, right) { context = right }
                    else if expected.unionAlternatives != nil,
                            inputs.types.canProjectRead(left, to: expected),
                            inputs.types.canProjectRead(right, to: expected) { context = expected }
                    else if case .union = ancestors.last?.operation,
                            case .set(let a) = left, case .set(let b) = right,
                            a.resolved, b.resolved,
                            !inputs.types.canProjectRead(a, to: b), !inputs.types.canProjectRead(b, to: a),
                            let disjoint = try? CompiledValueType.preservingUnion(a, b, namedDomains: namedDomains) {
                        context = .set(disjoint)
                    }
                    else if let common = try? Self.operandContext(left, right) { context = common }
                    else if left.recordFields != nil && right.recordFields != nil {
                        context = try CompiledValueType.preservingUnion(left, right, namedDomains: namedDomains)
                    } else { context = try Self.operandContext(left, right) }
                    let offset: Int = if case .ifThenElse = ancestors.last?.operation { 1 } else { 0 }
                    pending.append(.result(context))
                    // Recheck only branches whose context changed, preserving
                    // the same left-to-right order as initial branch checking.
                    if context != expected {
                        if right != context {
                            pending.append(contentsOf: [
                                .discard,
                                .retainOperand(offset + 1), .check(no, expected: context),
                            ])
                        }
                        if left != context {
                            pending.append(contentsOf: [
                                .discard,
                                .retainOperand(offset), .check(yes, expected: context),
                            ])
                        }
                    }
                    }()
                case .setOperands(let lhs, let rhs, let expected):
                    try { () throws in
                    guard let compared = results.popLast() else {
                        throw CompiledValueType.diagnostic("checking", "missing checked set operand types")
                    }
                    let context = try Self.operandContext(compared, expected)
                    _ = try element(context)
                    if context == compared {
                        results.append(context)
                        return
                    }
                    pending.append(contentsOf: [
                        .retainOperand(1), .check(rhs, expected: context),
                        .discard, .retainOperand(0), .check(lhs, expected: context),
                    ])
                    }()
                case .membership(let expected):
                    try { () throws in
                    guard let value = results.popLast(), let domain = results.popLast(),
                          let expression = ancestors.last, let operands = operandFrames.last else {
                        throw CompiledValueType.diagnostic("checking", "missing checked membership operands")
                    }
                    let context = try Self.operandContext(element(domain), value)
                    pending.append(.finishMembership(expected: expected))
                    for (index, target) in [(0, context), (1, CompiledValueType.set(context))].reversed() {
                        if operands[index]?.resultType != target {
                            pending.append(contentsOf: [
                                .discard, .retainOperand(index),
                                .check(expression.children[index], expected: target),
                            ])
                        }
                    }
                    }()
                case .finishMembership(let expected):
                    try { () throws in
                    guard let operands = operandFrames.last,
                          let value = operands[0], let domain = operands[1] else {
                        throw CompiledValueType.diagnostic("checking", "missing refined membership operands")
                    }
                    let checked = try checkedType(.bool, expected: expected, children: [value, domain])
                    results.append(checked.type)
                    try finish(checked, in: &self, refineOperands: false)
                    }()
                case .comparison(let expected), .subset(let expected):
                    try { () throws in
                    guard let context = results.popLast() else {
                        throw CompiledValueType.diagnostic("checking", "missing checked comparison operands")
                    }
                    if case .subset = task { _ = try element(context) }
                    let checked = try checkedType(.bool, expected: expected, operandContexts: [context, context])
                    results.append(checked.type)
                    try finish(checked, in: &self)
                    }()
                case .retainStructuredOperand(let role):
                    guard let completed, !structuredFrames.isEmpty else {
                        throw CompiledValueType.diagnostic("checking", "missing checked structured operand")
                    }
                    structuredFrames[structuredFrames.count - 1][role] = completed
                case .caseOperands(let role, let type, let expected):
                    try { () throws in
                    guard let node = ancestors.last, case .caseExpr(let selection) = node.operation else {
                        throw CompiledValueType.diagnostic("case", "missing selection")
                    }
                    guard let role else {
                        let checked = try checkedType(type, expected: expected)
                        results.append(checked.type)
                        try finish(checked, in: &self)
                        return
                    }
                    guard let operand = selection.operand(at: role) else {
                        throw CompiledValueType.diagnostic("case", "missing default operand")
                    }
                    let next = selection.successor(of: role)
                    switch role {
                    case .condition:
                        pending.append(contentsOf: [
                            .caseOperands(next, type: type, expected: expected),
                            .discard, .retainStructuredOperand(.selection(role)), .check(operand, expected: .bool)
                        ])
                    case .value, .otherwise:
                        pending.append(contentsOf: [
                            .caseValue(next, expected: expected),
                            .retainStructuredOperand(.selection(role)), .check(operand, expected: type)
                        ])
                    }
                    }()
                case .variantArm(let index, let type, let expected):
                    try { () throws in
                    guard let expression = ancestors.last, case .variantSwitch(let arms) = expression.operation,
                          let subject = operandFrames.last?[0] else {
                        throw CompiledValueType.diagnostic("variant", "missing checked switch")
                    }
                    guard case .named(let name) = subject.resultType, let variant = enums.variants[name] else {
                        throw CompiledValueType.diagnostic("variant", "a switch reads a value of an enum with payloads, "
                            + "not \(subject.resultType.swiftType)")
                    }
                    if index == expression.children.count {
                        let checked = try checkedType(type, expected: expected)
                        results.append(checked.type)
                        try finish(.init(type: checked.type, computationType: checked.computationType,
                            operandContexts: [subject.resultType] + Array(repeating: checked.computationType, count: arms.count)),
                            in: &self)
                        return
                    }
                    let arm = arms[index - 1]
                    guard let declared = variant.variantCase(named: arm.caseName), declared.payload.count == arm.binders.count else {
                        throw CompiledValueType.diagnostic("variant.\(name)", "\(name) has no case \(arm.caseName) "
                            + "with \(arm.binders.count) payload values")
                    }
                    for (binder, payload) in zip(arm.binders, declared.payload) {
                        if let binder { bindings[binder] = payload }
                    }
                    pending.append(contentsOf: [
                        .variantArmValue(index: index + 1, expected: expected),
                        .retainOperand(index), .check(expression.children[index], expected: type)
                    ])
                    }()
                case .variantArmValue(let index, let expected):
                    try { () throws in
                    guard let type = results.popLast() else {
                        throw CompiledValueType.diagnostic("variant", "missing checked switch arm")
                    }
                    pending.append(.variantArm(index: index, type: type, expected: expected))
                    }()
                case .caseValue(let next, let expected):
                    try { () throws in
                    guard let type = results.popLast() else {
                        throw CompiledValueType.diagnostic("case", "missing checked case value")
                    }
                    pending.append(.caseOperands(next, type: type, expected: expected))
                    }()
                case .finishCheckedOperands(let expected):
                    try { () throws in
                    guard let result = results.popLast() else {
                        throw CompiledValueType.diagnostic("checking", "missing checked result type")
                    }
                    let checked = try checkedType(result, expected: expected)
                    results.append(checked.type)
                    try finish(checked, in: &self, refineOperands: false)
                    }()
                case .finish(let expected):
                    try { () throws in
                    guard let result = results.popLast(), let expression = ancestors.last else {
                        throw CompiledValueType.diagnostic("checking", "missing checked expression type")
                    }
                    let checked = try finishExpression(expression, result: result, expected: expected)
                    results.append(checked.type)
                    try finish(checked, in: &self)
                    }()
                case .letBody(let id, let body, let expected):
                    try { () throws in
                    pending.append(contentsOf: [
                        .finishLetBody(id, body, original: bindings[id], expected: expected),
                        .check(body, expected: expected)
                    ])
                    }()
                case .finishLetBody(let id, let body, let original, let expected):
                    try { () throws in
                    // A later use can refine this binder; earlier uses must
                    // then be checked against the same native representation.
                    if bindings[id] != original {
                        _ = results.popLast()
                        pending.append(.letBody(id, body, expected: expected))
                    }
                    }()
                case .restoreValueBinding(let outer):
                    bindings[outer.id] = outer.type
                    bindingSources[outer.id] = outer.source
                    bindingDomains[outer.id] = outer.domain
                case .boundValue(let id, let check, let expected):
                    try { () throws in
                    ancestors.append(.boundValue(id))
                    operandFrames.append([:])
                    switch check {
                    case .checked(let checked):
                        results.append(checked.type)
                        try finish(checked, in: &self)
                    case .argument(let source, let refinement):
                        activeArgumentRefinements.insert(refinement)
                        suspendedScopes.append(self)
                        var caller = source.scope
                        caller.activeArgumentRefinements = activeArgumentRefinements
                        caller.activeOperators = activeOperators
                        caller.specializationResults.merge(specializationResults) { _, current in current }
                        self = caller
                        pending.append(contentsOf: [
                            .finishArgument(id, refinement),
                            .check(source.expression, expected: expected),
                        ])
                    case .domain(let domain):
                        activeBindingRefinements.insert(id)
                        pending.append(contentsOf: [
                            .finishBindingDomain(id),
                            .check(domain, expected: .set(expected)),
                        ])
                    }
                    }()
                case .recordContext(let expected):
                    try { () throws in
                    guard let expression = ancestors.last, case .recordAccess(let name) = expression.operation, let source = operandFrames.last?[0] else {
                        throw CompiledValueType.diagnostic("recordAccess", "missing checked record source")
                    }
                    pending.append(.finishRecordAccess(expected: expected))
                    if source.resultType == .unknown { return }
                    guard var fields = source.resultType.recordFields,
                          let index = fields.firstIndex(where: { $0.name == name }) else {
                        throw annotated(CompiledValueType.diagnostic("recordAccess",
                            "unknown record field '\(name)' in \(source.resultType.swiftType)"),
                            at: expression.children[0])
                    }
                    fields[index] = .init(name: name, type: try projectionStorageType(fields[index].type, expected: expected))
                    let context = try source.resultType.updatingRecordFields(fields)
                    if source.resultType != context {
                        pending.append(contentsOf: [.discard, .retainOperand(0), .check(expression.children[0], expected: context)])
                    }
                    }()
                case .finishRecordAccess(let expected):
                    try { () throws in
                    guard let expression = ancestors.last, case .recordAccess(let name) = expression.operation, let source = operandFrames.last?[0] else {
                        throw CompiledValueType.diagnostic("recordAccess", "missing checked record source")
                    }
                    let result: CompiledValueType
                    if let fields = source.resultType.recordFields,
                       let field = fields.first(where: { $0.name == name }) { result = field.type }
                    else { result = .unknown }
                    let checked = try checkedType(result, expected: expected, operandContexts: [source.resultType])
                    results.append(checked.type)
                    try finish(checked, in: &self)
                    }()
                case .tupleProjectionLiteral(let source):
                    try { () throws in
                    guard let operands = operandFrames.last else {
                        throw CompiledValueType.diagnostic("tupleAccess", "missing checked tuple literal")
                    }
                    let children = operands.sorted { $0.key < $1.key }.map(\.value)
                    let type = CompiledValueType.tuple(children.map(\.resultType))
                    operandFrames[operandFrames.count - 1] = [:]
                    if case .value = source.operation {
                        // Keep a formal tuple value as a literal after resolving its contextual member types.
                        pending.append(contentsOf: [.discard, .retainOperand(0), .check(source, expected: type)])
                    } else {
                        operandFrames[operandFrames.count - 1][0] = checkedOccurrence(source,
                            annotation: .init(type: type, computationType: type, children: children))
                    }
                    }()
                case .tupleProjectionContext(let index, let expected):
                    try { () throws in
                    guard let expression = ancestors.last, let source = operandFrames.last?[0] else {
                        throw CompiledValueType.diagnostic("tupleAccess", "missing checked tuple source")
                    }
                    let context: CompiledValueType
                    if case .tuple(var elements) = source.resultType {
                        guard index >= 1, index <= elements.count else {
                            throw CompiledValueType.diagnostic("tupleAccess", "index outside tuple shape")
                        }
                        elements[index - 1] = try projectionStorageType(elements[index - 1], expected: expected)
                        context = .tuple(elements)
                    } else {
                        context = try sequenceContext(source.resultType, element: expected)
                    }
                    if source.resultType != context {
                        pending.append(contentsOf: [.discard, .retainOperand(0), .check(expression.children[0], expected: context)])
                    }
                    }()
                case .finishTupleAccess(let index, let expected):
                    try { () throws in
                    guard let source = operandFrames.last?[0] else {
                        throw CompiledValueType.diagnostic("tupleAccess", "missing checked tuple source")
                    }
                    let result: CompiledValueType
                    if case .tuple(let elements) = source.resultType {
                        guard index >= 1, index <= elements.count else {
                            throw CompiledValueType.diagnostic("tupleAccess", "index outside tuple shape")
                        }
                        result = elements[index - 1]
                    } else {
                        result = try sequenceElementType(source.resultType)
                    }
                    let checked = try checkedType(result, expected: expected, children: [source])
                    results.append(checked.type)
                    try finish(checked, in: &self, refineOperands: false)
                    }()
                case .finishSequenceOperation(let expected):
                    try { () throws in
                    guard let expression = ancestors.last, let operands = operandFrames.last, let source = operands[0] else {
                        throw CompiledValueType.diagnostic("sequence", "missing checked sequence source")
                    }
                    let result: CompiledValueType
                    switch expression.operation {
                    case .tupleLength: result = .int
                    case .tupleHead, .tupleDynamicAccess: result = try sequenceElementType(source.resultType)
                    case .tupleTail, .tupleRemoving, .tuplePrefix, .tupleReplacing, .tupleSwapping:
                        result = try .array(sequenceElementType(source.resultType))
                    default: throw CompiledValueType.diagnostic("sequence", "unexpected sequence operation")
                    }
                    let operandContexts = operands.sorted { $0.key < $1.key }.map { $0.value.resultType }
                    let checked = try checkedType(result, expected: expected, operandContexts: operandContexts)
                    results.append(checked.type)
                    try finish(checked, in: &self)
                    }()
                case .applicationKey(let expected):
                    try { () throws in
                    guard case .functionApply = ancestors.last?.operation, let key = ancestors.last?.children[1], let source = operandFrames.last?[0] else {
                        throw CompiledValueType.diagnostic("function", "missing checked application source")
                    }
                    let keyType: CompiledValueType
                    switch source.resultType {
                    case .unknown:
                        pending.append(contentsOf: [.applicationSource(expected: expected), .check(key, expected: .unknown)])
                        return
                    case .dictionary(let domain, _): keyType = domain
                    case .array, .tuple: keyType = .int
                    case .record, .nominalRecord: keyType = .string
                    default: throw CompiledValueType.diagnostic("function", "expected a native dictionary, sequence, or record")
                    }
                    pending.append(contentsOf: [.finishApplication(expected: expected), .discard, .retainOperand(1), .check(key, expected: keyType)])
                    }()
                case .applicationSource(let expected):
                    try { () throws in
                    guard case .functionApply = ancestors.last?.operation, let source = ancestors.last?.children[0], let keyType = results.popLast() else {
                        throw CompiledValueType.diagnostic("function", "missing inferred application domain")
                    }
                    pending.append(contentsOf: [
                        .applicationKey(expected: expected), .discard, .retainOperand(0),
                        .check(source, expected: .dictionary(keyType, expected))
                    ])
                    }()
                case .finishApplication(let expected):
                    try { () throws in
                    guard case .functionApply = ancestors.last?.operation, let key = ancestors.last?.children[1],
                          let operands = operandFrames.last, let source = operands[0], let checkedKey = operands[1] else {
                        throw CompiledValueType.diagnostic("function", "missing checked application operands")
                    }
                    let result: CompiledValueType
                    var sourceType = source.resultType
                    switch source.resultType {
                    case .dictionary(let domain, let value):
                        result = try Self.operandContext(value, expected)
                        sourceType = .dictionary(domain, result)
                    case .array(let value):
                        result = try Self.operandContext(value, expected)
                        sourceType = .array(result)
                    case .tuple(let elements):
                        if case .value(.integer(let index)) = key.operation, index >= 1, index <= elements.count {
                            var hints = elements
                            hints[index - 1] = try Self.operandContext(elements[index - 1], expected)
                            sourceType = .tuple(hints)
                            result = hints[index - 1]
                        } else if case .value(.integer) = key.operation, expected != .unknown {
                            result = expected
                        } else {
                            result = try elements.reduce(expected, CompiledValueType.merge)
                            sourceType = .tuple(elements.map { _ in result })
                        }
                    case .record(let fields), .nominalRecord(_, let fields):
                        if case .value(.string(let name)) = key.operation {
                            if let selected = fields.first(where: { $0.name == name }) {
                                result = try Self.operandContext(selected.type, expected)
                                sourceType = try source.resultType.updatingRecordFields(fields.map { .init(name: $0.name, type: $0.name == name ? result : $0.type) })
                            } else { result = expected }
                        } else {
                            result = try fields.map(\.type).reduce(expected, CompiledValueType.merge)
                            sourceType = try source.resultType.updatingRecordFields(fields.map { .init(name: $0.name, type: result) })
                        }
                    default: throw CompiledValueType.diagnostic("function", "expected a native dictionary, sequence, or record")
                    }
                    let checked = try checkedType(result, expected: expected, operandContexts: [sourceType, checkedKey.resultType])
                    results.append(checked.type)
                    try finish(checked, in: &self)
                    }()
                case .updateKey(let expected):
                    try { () throws in
                    guard case .except = ancestors.last?.operation, let key = ancestors.last?.children[1], let source = operandFrames.last?[0] else {
                        throw CompiledValueType.diagnostic("except", "missing checked update source")
                    }
                    let keyType: CompiledValueType
                    switch source.resultType {
                    case .array, .tuple: keyType = .int
                    case .dictionary(let domain, _): keyType = domain
                    case .record, .nominalRecord: keyType = .string
                    case .unknown: keyType = .unknown
                    default: throw CompiledValueType.diagnostic("except", "unsupported update shape \(source.resultType.swiftType)")
                    }
                    pending.append(contentsOf: [.updateValue(expected: expected), .discard, .retainOperand(1), .check(key, expected: keyType)])
                    }()
                case .updateValue(let expected):
                    try { () throws in
                    guard case .except = ancestors.last?.operation, let key = ancestors.last?.children[1], let value = ancestors.last?.children[2], let source = operandFrames.last?[0] else {
                        throw CompiledValueType.diagnostic("except", "missing checked update key")
                    }
                    let valueType: CompiledValueType
                    switch source.resultType {
                    case .array(let item), .dictionary(_, let item): valueType = item
                    case .tuple(let slots):
                        guard case .value(.integer(let index)) = key.operation, index > 0, index <= slots.count else {
                            throw CompiledValueType.diagnostic("except", "expected a constant tuple index within the declared slots")
                        }
                        valueType = slots[index - 1]
                    case .record(let fields), .nominalRecord(_, let fields):
                        if case .value(.string(let name)) = key.operation {
                            valueType = fields.first { $0.name == name }?.type ?? .unknown
                        } else {
                            let item = fields.first?.type ?? .unknown
                            guard fields.allSatisfy({ $0.type == item }) else {
                                throw CompiledValueType.diagnostic("except", "dynamic record keys require homogeneous field types")
                            }
                            valueType = item
                        }
                    case .unknown: valueType = .unknown
                    default: throw CompiledValueType.diagnostic("except", "unsupported update shape \(source.resultType.swiftType)")
                    }
                    pending.append(contentsOf: [.finishUpdate(expected: expected), .discard, .retainOperand(2), .check(value, expected: valueType)])
                    }()
                case .finishUpdate(let expected):
                    try { () throws in
                    guard let operands = operandFrames.last,
                          let source = operands[0], let key = operands[1], let value = operands[2] else {
                        throw CompiledValueType.diagnostic("except", "missing checked update operands")
                    }
                    let result: CompiledValueType
                    switch source.resultType {
                    case .array: result = .array(value.resultType)
                    case .dictionary(let domain, _): result = .dictionary(domain, value.resultType)
                    case .record, .nominalRecord, .tuple: result = source.resultType
                    case .unknown: result = .dictionary(key.resultType, value.resultType)
                    default: throw CompiledValueType.diagnostic("except", "unsupported update shape \(source.resultType.swiftType)")
                    }
                    let checked = try checkedType(result, expected: expected)
                    results.append(checked.type)
                    try finish(.init(type: checked.type, computationType: checked.computationType,
                        operandContexts: [checked.computationType, key.resultType, value.resultType]), in: &self)
                    }()
                case .recordFields(var remaining, let expected):
                    try { () throws in
                    guard let field = remaining.popFirst() else { return }
                    let hints = expected.recordFields ?? []
                    pending.append(contentsOf: [
                        .recordFields(remaining, expected: expected), .discard,
                        .retainOperand(remaining.startIndex - 1),
                        .check(field.value, expected: hints.first { $0.name == field.name }?.type ?? .unknown)
                    ])
                    }()
                case .finishRecord(let expected):
                    try { () throws in
                    guard case .recordLiteral(let record) = ancestors.last?.operation, let operands = operandFrames.last else {
                        throw CompiledValueType.diagnostic("record", "missing checked record")
                    }
                    let fields = try record.enumerated().map { index, name -> CompiledFieldType in
                        guard let child = operands[index] else {
                            throw CompiledValueType.diagnostic("record", "missing checked field")
                        }
                        return .init(name: name, type: child.resultType)
                    }
                    if case .named(let name) = expected, let variant = enums.variants[name],
                       case .value(.string(let tag))? = ancestors.last?.children.first?.operation,
                       let declared = variant.variantCase(tagged: tag) {
                        let declaredFields = Self.variantFields(declared)
                        for (field, declaration) in zip(fields, declaredFields) {
                            _ = try CompiledValueType.merge(declaration.type, field.type)
                        }
                        let checked = try checkedType(expected, expected: expected, operandContexts: declaredFields.map(\.type))
                        results.append(checked.type)
                        try finish(checked, in: &self)
                        return
                    }
                    let operandContexts = fields.map(\.type)
                    let result: CompiledValueType
                    if case .nominalRecord(_, let declared) = expected {
                        guard Set(fields.map(\.name)) == Set(declared.map(\.name)), fields.count == declared.count else {
                            throw CompiledValueType.diagnostic("record", "constructor fields must match \(expected.swiftType)")
                        }
                        result = try expected.updatingRecordFields(declared.map { declaration in
                            let field = fields.first { $0.name == declaration.name }!
                            return .init(name: field.name, type: try CompiledValueType.merge(declaration.type, field.type))
                        })
                    } else { result = .record(fields.sorted { $0.name < $1.name }) }
                    let checked = try checkedType(result, expected: expected, operandContexts: operandContexts)
                    results.append(checked.type)
                    try finish(checked, in: &self)
                    }()
                case .finishAssertView(let shape, let expected):
                    try { () throws in
                    guard let source = operandFrames.last?[0] else {
                        throw CompiledValueType.diagnostic("view", "missing checked view operand")
                    }
                    let asserted = try inputs.types.declaredView(shape, in: source.resultType) ?? inputs.types.resolve(shape)
                    let checked = try checkedType(asserted, expected: expected)
                    results.append(checked.type)
                    try finish(checked, in: &self, refineOperands: false)
                    }()
                case .finishTuple(let expected):
                    try { () throws in
                    guard let tuple = ancestors.last, let operands = operandFrames.last else {
                        throw CompiledValueType.diagnostic("checking", "missing checked tuple")
                    }
                    let types = try tuple.children.indices.map { index in
                        guard let child = operands[index] else {
                            throw CompiledValueType.diagnostic("checking", "missing checked operand")
                        }
                        return child.resultType
                    }
                    let checked = try tupleLiteralType(types, expected: expected)
                    results.append(checked.type)
                    try finish(checked, in: &self)
                    }()
                case .sequenceContext(let element, let expression):
                    try { () throws in
                    guard let type = results.popLast() else {
                        throw CompiledValueType.diagnostic("sequence", "missing checked sequence")
                    }
                    if case .tupleLength = ancestors.last?.operation, case .tuple = type {
                        results.append(type)
                        return
                    }
                    let context = try sequenceContext(type, element: element)
                    if type == context { results.append(type) }
                    else { pending.append(.check(expression, expected: context)) }
                    }()
                case .domainArgument(let isFunction, let expected):
                    try { () throws in
                    guard let domain = results.popLast(), let expression = ancestors.last else {
                        throw CompiledValueType.diagnostic("checking", "missing argument domain")
                    }
                    let key = try element(domain)
                    pending.append(contentsOf: [.finishCheckedOperands(expected: expected), .result(isFunction ? .int : .bool),
                        .discard, .retainOperand(0), .check(expression.children[0], expected: isFunction ? .dictionary(key, .int) : key)])
                    }()
                case .sequenceBodyContext(let scope, let expected):
                    try { () throws in
                    guard let type = results.last else {
                        throw CompiledValueType.diagnostic("sequence", "missing source for bound expression")
                    }
                    let hint: CompiledValueType = if case .selection = scope, case .array(let item) = expected { item } else { .unknown }
                    let item = try projectionStorageType(sequenceElementType(type), expected: hint)
                    pending.append(contentsOf: [.bindSequenceBody(scope, item: item, expected: expected),
                        retain(scope.sequence.role), .sequenceContext(element: item, source: scope.sequence.expression)])
                    }()
                case .bindSequenceBody(let scope, let item, let expected):
                    _ = results.popLast()
                    bindSequenceElement(scope.member, type: item, source: scope.sequence.expression)
                    let bodyType: CompiledValueType = if case .fold = scope {
                        retained(.fold(.initial))?.resultType ?? .unknown
                    } else { .bool }
                    pending.append(contentsOf: [.sequenceBodyResult(scope, item: item, expected: expected),
                        retain(scope.body.role), .check(scope.body.expression, expected: bodyType)])
                case .sequenceBodyResult(let scope, let item, let expected):
                    guard let body = results.popLast() else {
                        throw CompiledValueType.diagnostic("sequence", "missing checked body")
                    }
                    pending.append(.refineBodySequence(scope, item: item, result: body, expected: expected))
                    if case .fold(let fold) = scope, retained(.fold(.initial))?.resultType != body {
                        pending.append(contentsOf: [.discard, .retainStructuredOperand(.fold(.initial)), .check(fold.initial, expected: body)])
                    }
                case .refineBodySequence(let scope, let item, let result, let expected):
                    try { () throws in
                    let sequence = scope.sequence
                    guard let source = retained(sequence.role) else {
                        throw CompiledValueType.diagnostic("sequence", "missing checked source")
                    }
                    let selected = bindings[scope.member] ?? item
                    let resultType: CompiledValueType = if case .selection = scope { .array(selected) } else { result }
                    pending.append(contentsOf: [.finishCheckedOperands(expected: expected), .result(resultType)])
                    let type = try sequenceContext(source.resultType, element: selected)
                    if source.resultType != type {
                        pending.append(contentsOf: [.discard, retain(sequence.role), .check(sequence.expression, expected: type)])
                    }
                    }()
                case .sequenceReplacement(let value):
                    try { () throws in
                    guard let source = operandFrames.last?[0] else {
                        throw CompiledValueType.diagnostic("sequence", "missing checked sequence for a replacement")
                    }
                    pending.append(contentsOf: [.discard, .retainOperand(2),
                        .check(value, expected: try sequenceElementType(source.resultType))])
                    }()
                case .sequenceValue(let value, let expected):
                    try { () throws in
                    guard let source = results.last, let expression = ancestors.last else {
                        throw CompiledValueType.diagnostic("sequence", "missing checked construction source")
                    }
                    let element = try sequenceElementType(source)
                    pending.append(contentsOf: [.finishSequenceConstruction(expected: expected), .retainOperand(1)])
                    if case .tupleConcatenate = expression.operation {
                        pending.append(contentsOf: [.sequenceContext(element: element, source: value), .check(value, expected: .unknown)])
                    } else {
                        pending.append(.check(value, expected: element))
                    }
                    }()
                case .finishSequenceConstruction(let expected):
                    try { () throws in
                    guard let value = results.popLast(), let source = results.popLast(), let expression = ancestors.last else {
                        throw CompiledValueType.diagnostic("sequence", "missing checked construction operands")
                    }
                    let valueElement: CompiledValueType
                    if case .tupleConcatenate = expression.operation { valueElement = try sequenceElementType(value) }
                    else { valueElement = value }
                    let element = try CompiledValueType.merge(sequenceElementType(source), valueElement)
                    let valueContext: CompiledValueType
                    if case .tupleConcatenate = expression.operation { valueContext = try sequenceContext(value, element: element) }
                    else { valueContext = element }
                    let checked = try checkedType(.array(element), expected: expected,
                        operandContexts: [sequenceContext(source, element: element), valueContext])
                    results.append(checked.type)
                    try finish(checked, in: &self)
                    }()
                case .completeOccurrence(let annotation):
                    try { () throws in
                    try finish(annotation, in: &self, refineOperands: false)
                    }()
                case .result(let type):
                    try { () throws in
                    results.append(type)
                    }()
                case .retainOperand(let index):
                    try { () throws in
                    guard let completed, !operandFrames.isEmpty else {
                        throw CompiledValueType.diagnostic("checking", "missing checked operand")
                    }
                    operandFrames[operandFrames.count - 1][index] = completed
                    }()
                case .discard:
                    _ = results.popLast()
                }
            } catch {
                if let trial = trials.last {
                    restore(trial)
                    self = trial.scope
                    pending.append(.nextUnionAlternative)
                    continue
                }
                while let caller = suspendedScopes.popLast() { self = caller }
                activeArgumentRefinements = initialArgumentRefinements
                activeBindingRefinements = initialBindingRefinements
                if let diagnostic = error as? CompilationDiagnostic {
                    throw ancestors.reversed().reduce(diagnostic) { annotated($0, at: $1) }
                }
                throw error
            }
        }
        guard let completed else {
            throw CompiledValueType.diagnostic("checking", "missing checked expression")
        }
        return completed
    }

    private func finishExpression(
        _ expression: IRExpr, result: CompiledValueType, expected: CompiledValueType
    ) throws -> CheckedType {
        let checked = try checkedType(result, expected: expected)
        let type = checked.computationType
        let operands: [CompiledValueType]
        switch expression.operation {
        case .add, .subtract, .multiply, .divide, .integerDivide, .modulo, .swiftQuotient, .swiftRemainder, .lessThan, .lessOrEqual,
             .greaterThan, .greaterOrEqual, .integerRange:
            operands = [.int, .int]
        case .negate: operands = [.int]
        case .and, .or: operands = [.bool, .bool]
        case .not: operands = [.bool]
        case .ifThenElse: operands = [.bool, type, type]
        case .union, .intersection, .setDifference: operands = [type, type]
        case .setLiteral:
            let values = expression.children

            operands = Array(repeating: try element(type), count: values.count)
        case .letValue(let id, _): operands = [bindings[id] ?? .unknown, type]
        case .letIn: operands = [type]
        case .functionLiteral:
            guard case .dictionary(let key, let value) = type else {
                throw CompiledValueType.diagnostic("function", "expected dictionary representation")
            }
            operands = [.set(key), value]
        case .setMap(let id):
            operands = [try element(type), .set(bindings[id] ?? .unknown)]
        case .forAll(let id), .exists(let id):
            operands = [.set(bindings[id] ?? .unknown), .bool]
        default:
            throw CompiledValueType.diagnostic("checking", "missing operand types for \(expression.diagnosticName)")
        }
        return .init(type: checked.type, computationType: type, operandContexts: operands)
    }

    private mutating func inferResolved(_ expression: IRExpr, expected: CompiledValueType = .unknown) throws -> CheckedType {
        let result: CompiledValueType
        switch expression.operation {
        case .checkingRegister(let id):
            guard let type = inputs.checkingRegisterTypes[id] else {
                throw CompiledValueType.diagnostic("checkingRegister", "register has no declared type")
            }
            return try checkedType(type, expected: expected)
        case .checkingLevel: return try checkedType(.int, expected: expected)
        case .checkingDiameter: return try checkedType(.int, expected: expected)
        case .integerSet: return try checkedType(.set(.int), expected: expected)
        case .stringSet: return try checkedType(.set(.string), expected: expected)
        case .typeParameterValues(let name): return try checkedType(.set(.parameter(name)), expected: expected)
        case .value(let value):
            let type = try literal(value, expected: expected)
            return .init(type: type, computationType: type)
        case .stateVariable(let id):
            guard let existing = variables[id] else {
                throw CompiledValueType.diagnostic("variable[\(id.ordinal)]", "no declaration for the state variable")
            }
            if inputs.types.canProjectRead(existing, to: expected) { return .init(type: expected, computationType: existing) }
            else { result = try CompiledValueType.merge(existing, expected); variables[id] = result }
        case .controlLocation: result = .controlLocation
        default: throw CompiledValueType.diagnostic("expression", "expression is outside the native machine subset: \(expression.diagnosticName)")
        }
        return try checkedType(result, expected: expected)
    }
}
