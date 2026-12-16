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
    package private(set) var actions: [CompiledAction]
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
        for index in actions.indices where actions[index].guardOutlining == nil {
            actions[index].guardOutlining = GuardOutlining(actions[index], checkingRegisters: !checkingRegisterInitializations.isEmpty)
        }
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
        try .init(
            checkDeadlock: checkDeadlock,
            parameterDomains: parameterDomains.mapValues(transform),
            checkingRegisterInitializations: checkingRegisterInitializations.mapValues(transform),
            namedViews: try namedViews.map { ($0.name, try transform($0.expression)) },
            namedPostconditions: try namedPostconditions.map { try $0.map(transform) },
            validationScenarios: try validationScenarios.map { scenario -> CompiledValidationScenario in
                let bindings = try scenario.bindings.mapValues(transform)
                let view = try scenario.view.map(transform)
                let postcondition = try scenario.postcondition.map(transform)
                return .init(publicActionNames: scenario.publicActionNames, name: scenario.name, displayLabel: scenario.displayLabel,
                    bindings: bindings, expectations: scenario.expectations,
                    deadlockExpectation: scenario.deadlockExpectation,
                    checks: scenario.checks, checkDeadlock: scenario.checkDeadlock,
                    behavior: scenario.behavior, checkingMode: scenario.checkingMode,
                    symmetry: scenario.symmetry, fairnessProfileIndex: scenario.fairnessProfileIndex,
                    view: view, postcondition: postcondition,
                    postconditionName: scenario.postconditionName,
                    postconditionExpectation: scenario.postconditionExpectation)
            },
            initializations: initializations.map {
                (variable: $0.variable, initialization: try $0.initialization.map(transform))
            },
            initialInvariant: initialInvariant,
            actions: actions.map { try $0.map(transform) },
            enabledActionIndices: enabledActionIndices,
            enabledActionDependencies: enabledActionDependencies,
            invariants: invariants.map { try $0.map(transform) },
            reachabilityProperties: reachabilityProperties.map { try $0.map(transform) },
            temporalProperties: temporalProperties.map { property in
                try .init(id: property.id, name: property.name,
                    expression: property.expression.map { try $0.map(transform) },
                    bindings: property.bindings.map { try $0.map(transform) })
            },
            fairness: fairness.map { try $0.map(transform) },
            fairnessProfiles: try fairnessProfiles.map { profile in
                .init(name: profile.name, operatorName: profile.operatorName,
                    excludedActions: profile.excludedActions,
                    fairness: try profile.fairness.map { try $0.map(transform) })
            },
            constraint: constraint.map { try $0.map(transform) },
            actionConstraint: actionConstraint.map { try $0.map(transform) },
            assume: assume.map { try $0.map(transform) })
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
