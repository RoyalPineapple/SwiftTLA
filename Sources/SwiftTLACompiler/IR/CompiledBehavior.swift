import SwiftTLA
/// The transition relation and its properties, shared by compiler stages and backends.
package struct CompiledBehavior: Sendable {
    package let checkDeadlock: Bool
    package let parameterDomains: [BinderID: IRExpr]
    package let checkingRegisterInitializations: [CheckingRegisterID: IRExpr]
    package var namedViews: [(name: String, expression: IRExpr)] = []
    package var validationViews: [(index: Int, expression: IRExpr)] {
        let inline = validationScenarios.enumerated().compactMap { index, scenario in
            scenario.view.map { (index, $0) }
        }
        return inline + namedViews.enumerated().map { (validationScenarios.count + $0.offset, $0.element.expression) }
    }
    package var namedPostconditions: [CompiledNamedPostcondition] = []
    package var validationPostconditions: [(index: Int, name: String, expression: IRExpr)] {
        let inline: [(index: Int, name: String, expression: IRExpr)] = validationScenarios.enumerated().compactMap { index, scenario in
            scenario.postconditionName.flatMap { name in scenario.postcondition.map { (index, name, $0) } }
        }
        return inline + namedPostconditions.enumerated().map {
            (validationScenarios.count + $0.offset, $0.element.name, $0.element.expression)
        }
    }
    package let validationScenarios: [CompiledValidationScenario]
    package let initializations: [(variable: VariableID, initialization: CompiledVariableInitialization)]
    package let initialInvariant: PropertyID?
    package private(set) var actions: CompiledActionCatalog
    /// Indices into actions, with ENABLED dependencies before their users.
    package let enabledActionIndices: [Int]
    /// Transitive ENABLED dependencies, excluding the action itself.
    package let enabledActionDependencies: [ActionID: Set<ActionID>]
    package private(set) var invariants: [CompiledStatePredicate]
    package private(set) var reachabilityProperties: [CompiledStatePredicate]
    package private(set) var temporalProperties: [CompiledTemporal<CompiledStateQuery>]
    package let fairness: [CompiledFairnessCondition]
    package let fairnessProfiles: [CompiledFairnessProfile]
    package let constraint: CompiledStateQuery?
    package let actionConstraint: CompiledStateQuery?
    package let assume: CompiledStateQuery?

    mutating func outlineGuards() {
        actions.outlineGuards(checkingRegisters: !checkingRegisterInitializations.isEmpty)
    }

    mutating func resolveActionNames(reserving names: Set<String>, preservingDirectNext: Bool) {
        actions.resolveNames(reserving: names, preservingDirectNext: preservingDirectNext)
    }

    mutating func resolvePropertyNames(_ names: [PropertyID: String]) {
        invariants = invariants.map { .init(id: $0.id, name: names[$0.id]!, predicate: $0.predicate) }
        reachabilityProperties = reachabilityProperties.map { .init(id: $0.id, name: names[$0.id]!, predicate: $0.predicate) }
        temporalProperties = temporalProperties.map {
            .init(id: $0.id, name: names[$0.id]!, expression: $0.expression, bindings: $0.bindings)
        }
    }

    package func map(
        _ transform: (IRExpr) throws -> IRExpr
    ) rethrows -> CompiledBehavior {
        try traverse(mode: .rewrite, observe: { _, _ in }) { expression, _, _ in
            try transform(expression)
        }
    }

    func traverse(
        mode: IRStructuralMode, observe: IRStructuralObserver,
        expression: IRStructuralExpression
    ) rethrows -> Self {
        let root = IRStructuralScope()
        let parameterDomains = try mode.mapValues(parameterDomains) { try expression($0, root, .domain) }
        let registerInitializations = try mode.mapValues(checkingRegisterInitializations) {
            try expression($0, root, .initializer)
        }
        let views = try mode.map(namedViews) { view in
            let value = try expression(view.expression, root, .view)
            return (view.name, value)
        }
        let postconditions = try mode.map(namedPostconditions) { postcondition in
            let value = try expression(postcondition.expression, root, .postcondition)
            return mode.assemble(postcondition) {
                .init(swiftName: postcondition.swiftName, name: postcondition.name, expression: value)
            }
        }
        let scenarios = try mode.map(validationScenarios) { scenario in
            let scope = IRStructuralScope(.scenario(scenario.name))
            let bindings = try mode.mapValues(scenario.bindings) { try expression($0, scope, .value) }
            let view = try scenario.view.map { try expression($0, scope, .view) }
            let postcondition = try scenario.postcondition.map { try expression($0, scope, .postcondition) }
            return mode.assemble(scenario) {
                .init(publicActionNames: scenario.publicActionNames, name: scenario.name, displayLabel: scenario.displayLabel,
                    bindings: bindings, expectations: scenario.expectations, deadlockExpectation: scenario.deadlockExpectation,
                    checks: scenario.checks, checkDeadlock: scenario.checkDeadlock, behavior: scenario.behavior,
                    checkingMode: scenario.checkingMode, symmetry: scenario.symmetry, fairnessProfileIndex: scenario.fairnessProfileIndex,
                    view: view, postcondition: postcondition, postconditionName: scenario.postconditionName,
                    postconditionExpectation: scenario.postconditionExpectation)
            }
        }
        let initializations = try mode.map(initializations) { entry in
            let initialization = try entry.initialization.map { try expression($0, root, .initializer) }
            return (variable: entry.variable, initialization: initialization)
        }
        let actions = try actions.traverse(mode: mode, observe: observe, expression: expression)
        let invariants = try mode.map(invariants) { predicate in
            try predicate.map { try expression($0, .init(.property(predicate.id)), .condition) }
        }
        let reachability = try mode.map(reachabilityProperties) { predicate in
            try predicate.map { try expression($0, .init(.property(predicate.id)), .condition) }
        }
        let temporals = try mode.map(temporalProperties) { property in
            let scope = IRStructuralScope(.property(property.id))
            let predicateScope = scope.binding(property.bindings.map(\.binder))
            let condition: TemporalCondition<CompiledStateQuery>
            switch mode {
            case .read:
                for predicate in property.expression.predicates {
                    _ = try expression(predicate.expression, predicateScope, .condition)
                }
                condition = property.expression
            case .rewrite:
                condition = try property.expression.map { predicate in
                    try predicate.map { try expression($0, predicateScope, .condition) }
                }
            }
            var bindingScope = scope
            let bindings = try mode.map(property.bindings) { binding in
                let value = try binding.map { try expression($0, bindingScope, .domain) }
                bindingScope = bindingScope.binding(binding.binder)
                return value
            }
            return mode.assemble(property) {
                .init(id: property.id, name: property.name, expression: condition, bindings: bindings)
            }
        }
        let fairness = try mode.map(fairness) { try $0.traverse(mode: mode, expression: expression) }
        let profiles = try mode.map(fairnessProfiles) { profile in
            let conditions = try mode.map(profile.fairness) { try $0.traverse(mode: mode, expression: expression) }
            return mode.assemble(profile) {
                .init(name: profile.name, operatorName: profile.operatorName, excludedActions: profile.excludedActions, fairness: conditions)
            }
        }
        let constraint = try constraint.map { try $0.map { try expression($0, root, .condition) } }
        let actionConstraint = try actionConstraint.map { try $0.map { try expression($0, root, .condition) } }
        let assume = try assume.map { try $0.map { try expression($0, root, .condition) } }
        return mode.assemble(self) {
            .init(checkDeadlock: checkDeadlock, parameterDomains: parameterDomains,
                checkingRegisterInitializations: registerInitializations, namedViews: views, namedPostconditions: postconditions,
                validationScenarios: scenarios, initializations: initializations, initialInvariant: initialInvariant, actions: actions,
                enabledActionIndices: enabledActionIndices, enabledActionDependencies: enabledActionDependencies,
                invariants: invariants, reachabilityProperties: reachability, temporalProperties: temporals,
                fairness: fairness, fairnessProfiles: profiles, constraint: constraint, actionConstraint: actionConstraint, assume: assume)
        }
    }

}

package struct CompiledNamedPostcondition: Sendable {
    package let swiftName: String
    package let name: String
    package let expression: IRExpr

    package func map(_ transform: (IRExpr) throws -> IRExpr) rethrows -> Self {
        try .init(swiftName: swiftName, name: name, expression: transform(expression))
    }
}

package struct CompiledFairnessProfile: Sendable {
    package let name: String
    package let operatorName: String
    package let excludedActions: Set<ActionID>
    package let fairness: [CompiledFairnessCondition]
}

package struct CompiledValidationScenario: Sendable {
    package let publicActionNames: [String]
    package let name: String
    package let displayLabel: String?
    package let bindings: [BinderID: IRExpr]
    package let expectations: [PropertyID: ValidationExpectation]
    package let deadlockExpectation: ValidationExpectation?
    package let checks: Set<PropertyID>
    package let checkDeadlock: Bool
    package let behavior: ModelBehavior
    package let checkingMode: ValidationCheckingMode
    package let symmetry: SymmetrySet?
    package let fairnessProfileIndex: Int?
    package let view: IRExpr?
    package let postcondition: IRExpr?
    package let postconditionName: String?
    package let postconditionExpectation: ValidationExpectation?
}

extension CompiledFairnessCondition {
    fileprivate func traverse(
        mode: IRStructuralMode, expression: IRStructuralExpression
    ) rethrows -> Self {
        let root = IRStructuralScope()
        let projection = try projection.map { try expression($0, root, .fairnessProjection) }
        let preserved = try preserved.map { try expression($0, root, .fairnessPreserved) }
        return mode.assemble(self) {
            .init(scope: scope, isStrong: isStrong, projection: projection, preserved: preserved, enabledActions: enabledActions)
        }
    }
}
