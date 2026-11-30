extension CompiledProgram {
    /// Coverage of the configured representation is assessed on the resolved root.
    /// All of its rendered consumers must be in the same representation region.
    var isEligibleForConfiguredInt64: Bool {
        let ids = Set(layout.variables.map(\.id))
        guard !ids.isEmpty,
              Set(variableTypes.keys) == ids,
              variableTypes.values.contains(.int),
              layout.variables.allSatisfy({ variable in
                  variable.declaration.origin == .source
                      && Self.isConfiguredScalar(variableTypes[variable.id])
                      && (variable.resolvedValueType == nil || variable.resolvedValueType == variableTypes[variable.id])
              }),
              layout.parameters.isEmpty, layout.checkingRegisters.isEmpty,
              layout.procedures.isEmpty, layout.moduleInstances.isEmpty,
              moduleMetadata.constants.isEmpty, moduleMetadata.formalParameters.isEmpty,
              moduleMetadata.modelValueNames.isEmpty, moduleMetadata.symmetrySets.isEmpty,
              moduleMetadata.imports.isEmpty,
              moduleMetadata.formalDefinitionCount == 0, moduleMetadata.recursiveFunctionCount == 0,
              formalModuleReplacements.isEmpty, functions.isEmpty, authoredAlgorithm == nil,
              refinements.isEmpty, generatedRefinements.isEmpty,
              behavior.initializations.count == ids.count,
              Set(behavior.initializations.map(\.variable)) == ids,
              behavior.parameterDomains.isEmpty, behavior.checkingRegisterInitializations.isEmpty,
              behavior.temporalProperties.isEmpty, behavior.fairness.isEmpty, behavior.fairnessProfiles.isEmpty,
              behavior.constraint == nil,
              behavior.actionConstraint == nil, behavior.assume == nil else {
            return false
        }

        var needsWide = false
        for (variable, initialization) in behavior.initializations {
            guard let type = variableTypes[variable] else { return false }
            switch initialization {
            case .value(let value):
                guard Self.hasConfiguredLiteral(value, type: type) else { return false }
                if Self.isWideLiteral(value) { needsWide = true }
            case .memberOf(let set):
                guard Self.isConfiguredLiteralSet(set, element: type) else { return false }
                if set.children.contains(where: Self.isWideLiteral) { needsWide = true }
            }
        }
        let predicates = behavior.invariants + behavior.reachabilityProperties
        guard predicates.allSatisfy({ $0.predicate.enabledActions.isEmpty
            && $0.predicate.expression.resultType == .bool
            && supportsConfiguredExpression($0.predicate.expression, allowsAdd: false, needsWide: &needsWide) }) else { return false }

        let predicateIDs = Set(predicates.map(\.id))
        guard behavior.validationScenarios.allSatisfy({ scenario in
            scenario.bindings.isEmpty && scenario.view == nil && scenario.postcondition == nil
                && scenario.symmetry == nil && scenario.fairnessProfileIndex == nil
                && scenario.checks.isSubset(of: predicateIDs)
        }) else { return false }

        guard behavior.actions.allSatisfy({ action in
            action.bindings.isEmpty && supportsConfiguredAction(action.body, needsWide: &needsWide)
        }) else { return false }
        return needsWide
    }

    private static func isConfiguredScalar(_ type: CompiledValueType?) -> Bool {
        type == .int || type == .bool
    }

    private static func hasConfiguredLiteral(_ expression: CompiledExpression, type: CompiledValueType) -> Bool {
        guard expression.resultType == type, expression.children.isEmpty else { return false }
        switch (type, expression.operation) {
        case (.int, .value(.integer)), (.bool, .value(.boolean)): return true
        default: return false
        }
    }

    private static func isConfiguredLiteralSet(_ expression: CompiledExpression, element: CompiledValueType) -> Bool {
        expression.operation == .setLiteral && expression.resultType == .set(element)
            && expression.children.allSatisfy { hasConfiguredLiteral($0, type: element) }
    }

    private static func isWideLiteral(_ expression: CompiledExpression) -> Bool {
        guard case .value(.integer(let value)) = expression.operation else { return false }
        return Int32(exactly: value) == nil
    }

    private func supportsConfiguredAction(_ root: CompiledActionExpr, needsWide: inout Bool) -> Bool {
        var pending = [root]
        while let node = pending.popLast() {
            switch node {
            case .assign(let target, let rhs):
                guard variableTypes[target] == rhs.resultType,
                      supportsConfiguredExpression(rhs, allowsAdd: true, needsWide: &needsWide) else { return false }
            case .unchanged(let target):
                guard Self.isConfiguredScalar(variableTypes[target]) else { return false }
            case .define(let binder, let value, let body):
                guard bindingTypes[binder] == value.resultType,
                      supportsConfiguredExpression(value, allowsAdd: true, needsWide: &needsWide) else { return false }
                pending.append(body)
            case .guard_(let condition):
                guard condition.resultType == .bool,
                      supportsConfiguredExpression(condition, allowsAdd: false, needsWide: &needsWide) else { return false }
            case .ifElse(let condition, let yes, let no):
                guard condition.resultType == .bool,
                      supportsConfiguredExpression(condition, allowsAdd: false, needsWide: &needsWide) else { return false }
                pending.append(no)
                pending.append(yes)
            case .and(let left, let right):
                pending.append(right)
                pending.append(left)
            case .existsAction, .or:
                return false
            }
        }
        return true
    }

    private func supportsConfiguredExpression(
        _ root: CompiledExpression, allowsAdd: Bool, needsWide: inout Bool
    ) -> Bool {
        var pending = [(root, allowsAdd)]
        while let (node, canAdd) = pending.popLast() {
            let type = node.resultType
            let children = node.children
            guard Self.isConfiguredScalar(type) else { return false }
            switch node.operation {
            case .value:
                guard Self.hasConfiguredLiteral(node, type: type) else { return false }
                if Self.isWideLiteral(node) { needsWide = true }
            case .stateVariable(let id):
                guard children.isEmpty, variableTypes[id] == type else { return false }
            case .boundValue(let id):
                guard children.isEmpty, bindingTypes[id] == type else { return false }
            case .add:
                guard canAdd, type == .int, children.map(\.resultType) == [.int, .int] else { return false }
                // Even small operands can cross the TLC limit after repeated writes.
                needsWide = true
            case .lessThan, .lessOrEqual, .greaterThan, .greaterOrEqual:
                guard type == .bool, children.map(\.resultType) == [.int, .int] else { return false }
            case .equal, .notEqual:
                guard type == .bool, children.count == 2, children[0].resultType == children[1].resultType else { return false }
            case .and, .or:
                guard type == .bool, children.map(\.resultType) == [.bool, .bool] else { return false }
            case .not:
                guard type == .bool, children.map(\.resultType) == [.bool] else { return false }
            case .ifThenElse:
                guard children.map(\.resultType) == [.bool, type, type] else { return false }
            case .letValue(let binder):
                guard children.count == 2, bindingTypes[binder] == children[0].resultType,
                      children[1].resultType == type else { return false }
                // Fallible sites inside a scalar LET need a scope-aware failure route.
                pending.append(contentsOf: children.map { ($0, false) })
                continue
            case .in:
                guard type == .bool, children.count == 2,
                      Self.isConfiguredScalar(children[0].resultType),
                      Self.isConfiguredLiteralSet(children[1], element: children[0].resultType) else { return false }
                if children[1].children.contains(where: Self.isWideLiteral) { needsWide = true }
                pending.append((children[0], canAdd))
                continue
            default:
                return false
            }
            pending.append(contentsOf: children.map { ($0, canAdd) })
        }
        return true
    }
}
