extension TLASpec {
    package func specializing(parameters: [String: StateExpr]) -> TLASpec {
        func state(_ expression: StateExpr) -> StateExpr {
            StateExpr.substituteVariables(parameters, in: expression)
        }
        func initialization(_ value: VariableInitialization) -> VariableInitialization {
            switch value {
            case .value, .closed: return value
            case .expression(let expression): return .expression(state(expression))
            case .memberOf(let set): return .memberOf(state(set))
            }
        }
        var specialized = self
        specialized.formalParameters.removeAll { parameters[$0.name] != nil }
        specialized.variables = variables.map {
            .init(name: $0.name, initialization: initialization($0.initialization), tlaName: $0.tlaName,
                displayLabel: $0.displayLabel, generatedSwiftType: $0.generatedSwiftType,
                resolvedValueType: $0.resolvedValueType, authoredSwiftType: $0.authoredSwiftType,
                origin: $0.origin, isControl: $0.isControl)
        }
        specialized.actions = actions.map { $0.substitutingVariables(parameters) }
        specialized.invariants = invariants.map { .init(name: $0.name, body: state($0.body), reference: $0.reference) }
        specialized.reachabilityProperties = reachabilityProperties.map { .init(name: $0.name, body: state($0.body), reference: $0.reference) }
        specialized.temporalProperties = temporalProperties.map { $0.substitutingVariables(parameters) }
        specialized.namedPostconditions = namedPostconditions.map { ($0.swiftName, $0.name, state($0.expression)) }
        func fairness(_ condition: FairnessCondition) -> FairnessCondition {
            if case .projected(let base, let projection) = condition {
                return .projected(fairness(base), state(projection))
            }
            if case .weakFairnessNextPreserving(let value) = condition {
                return .weakFairnessNextPreserving(state(value))
            }
            return condition
        }
        specialized.fairness = self.fairness.map(fairness)
        specialized.assumptions = assumptions.map { .init(state($0.expression), sourceOffset: $0.sourceOffset) }
        specialized.constraints = constraints.map { .init(state($0.expression), sourceOffset: $0.sourceOffset) }
        specialized.recursiveFuncs = recursiveFuncs.map { $0.substitutingVariables(parameters) }
        specialized.formalOperatorDefinitions = formalOperatorDefinitions.map { $0.substitutingVariables(parameters) }
        specialized.importConfigurations = importConfigurations.map { configuration in
            .init(moduleName: configuration.moduleName, replacements: configuration.replacements.map {
                .init(operatorName: $0.operatorName, definitionName: $0.definitionName, expression: state($0.expression))
            })
        }
        specialized.refinements = refinements.map { refinement in
            .init(name: refinement.name, instance: refinement.instance, operator: refinement.operator,
                mappings: refinement.mappings.map { .init(target: $0.target, source: state($0.source)) },
                reference: refinement.reference)
        }
        return specialized
    }
}
