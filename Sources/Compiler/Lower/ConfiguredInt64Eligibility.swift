import SwiftTLA
extension IRProgram {
    /// Which extra arithmetic operators a scalar root needs when it uses wire integers.
    /// Nil leaves the module on ordinary TLA+ integers.
    var configuredInt64Arithmetic: Set<CompiledOperation>? {
        let ids = Set(layout.variables.map(\.id))
        guard !ids.isEmpty,
              Set(variableTypes.keys) == ids,
              variableTypes.values.contains(.int),
              layout.variables.allSatisfy({ variable in
                  let type = variableTypes[variable.id]
                  if variable.declaration.origin == .programCounter {
                      return type == .controlLocation && variable.id == layout.programCounterID()
                  }
                  return variable.declaration.origin == .source && type != .controlLocation
                      && isConfiguredStorage(type)
                      && (variable.resolvedValueType == nil || variable.resolvedValueType == type)
              }),
              layout.checkingRegisters.isEmpty,
              layout.procedures.isEmpty, layout.moduleInstances.isEmpty,
              moduleMetadata.constants.isEmpty, moduleMetadata.formalParameters.isEmpty,
              moduleMetadata.modelValueNames.isEmpty, moduleMetadata.symmetrySets.isEmpty,
              moduleMetadata.imports.isEmpty,
              moduleMetadata.formalDefinitionCount == 0, moduleMetadata.recursiveFunctionCount == 0,
              formalModuleReplacements.isEmpty, functions.isEmpty,
              refinements.isEmpty, generatedRefinements.isEmpty,
              behavior.initializations.count == ids.count,
              Set(behavior.initializations.map(\.variable)) == ids,
              behavior.checkingRegisterInitializations.isEmpty,
              behavior.temporalProperties.isEmpty, behavior.fairnessProfiles.isEmpty,
              behavior.fairness.allSatisfy(supportsConfiguredFairness),
              behavior.constraint == nil,
              behavior.actionConstraint == nil, behavior.assume == nil else {
            return nil
        }

        // Every parameter is an Int. Its given value is written as a word in the configuration, so a parameter
        // needs no domain; a stated one must be a literal set or range, which the ASSUME writes as words.
        let parameterIDs = Set(layout.parameters.map(\.binder))
        guard parameterIDs.allSatisfy({ bindingTypes[$0] == .int }),
              behavior.parameterDomains.values.allSatisfy(isConfiguredIntegerParameterDomain) else { return nil }

        var extendedArithmetic: Set<CompiledOperation> = []
        var needsWide = behavior.parameterDomains.values.contains { domain in
            Self.isWideLiteral(domain) || domain.children.contains(where: Self.isWideLiteral)
        }
        for (variable, initialization) in behavior.initializations {
            guard let type = variableTypes[variable] else { return nil }
            switch initialization {
            case .value(let value):
                // A configured branch or dependent initializer can require a wide integer
                // before the first action runs. Check its operands as we do for assignments.
                guard value.resultType == type,
                      supportsConfiguredExpression(value, allowsArithmetic: true, needsWide: &needsWide,
                          extendedArithmetic: &extendedArithmetic) else { return nil }
            case .memberOf(let set):
                guard isConfiguredLiteralSet(set, element: type) else { return nil }
                if set.children.contains(where: Self.isWideLiteral) { needsWide = true }
            }
        }
        let predicates = behavior.invariants + behavior.reachabilityProperties
        guard predicates.allSatisfy({ $0.predicate.enabledActions.isEmpty
            && $0.predicate.expression.resultType == .bool
            && supportsConfiguredExpression($0.predicate.expression, allowsArithmetic: false, needsWide: &needsWide,
                extendedArithmetic: &extendedArithmetic) }) else { return nil }

        let predicateIDs = Set(predicates.map(\.id))
        guard behavior.validationViews.isEmpty,
              behavior.validationScenarios.allSatisfy({ scenario in
            scenario.bindings.keys.allSatisfy { parameterIDs.contains($0) }
                && scenario.symmetry == nil && scenario.fairnessProfileIndex == nil
                && scenario.expectations.keys.allSatisfy(predicateIDs.contains)
        }) else { return nil }

        guard behavior.actions.allSatisfy({ action in
            for binding in action.bindings {
                guard bindingTypes[binding.binder] == .int,
                      isConfiguredIntegerParameterDomain(binding.domain) else { return false }
                if Self.isWideLiteral(binding.domain) || binding.domain.children.contains(where: Self.isWideLiteral) {
                    needsWide = true
                }
            }
            return supportsConfiguredAction(action.body, needsWide: &needsWide, extendedArithmetic: &extendedArithmetic)
        }) else { return nil }
        return needsWide ? extendedArithmetic : nil
    }

    // A fair process names its actions without introducing any new integer expressions.
    // Projections, calls and quantified domains need their own wire conversion.
    private func supportsConfiguredFairness(_ condition: CompiledFairnessCondition) -> Bool {
        guard condition.projection == nil, condition.preserved == nil else { return false }
        switch condition.scope {
        case .next: return true
        case .action(let id): return behavior.actions[id.ordinal].bindings.isEmpty
        case .actionGroup(let ids): return ids.allSatisfy { behavior.actions[$0.ordinal].bindings.isEmpty }
        case .actionCall, .eachAction, .eachActionGroup: return false
        }
    }

    // Set algebra and sequence append preserve the member representation. Keep
    // indexes, cardinalities and other operations outside this storage rule.
    private func isConfiguredStorage(_ type: CompiledValueType?) -> Bool {
        switch type {
        case .set(.int)?, .set(.bool)?, .array(.int)?, .array(.bool)?: true
        default: isConfiguredScalar(type)
        }
    }

    private func isConfiguredScalar(_ type: CompiledValueType?) -> Bool {
        switch type {
        case .int?, .bool?: return true
        case .named(let name)?:
            guard let members = enums.domains[name], !members.isEmpty else { return false }
            return members.allSatisfy {
                if case .integer = $0 { return true }
                return false
            }
        default: return false
        }
    }

    private func hasConfiguredLiteral(_ expression: IRExpr, type: CompiledValueType) -> Bool {
        guard expression.resultType == type, expression.children.isEmpty else { return false }
        switch (type, expression.operation) {
        case (.int, .value(.integer)), (.bool, .value(.boolean)): return true
        case (.set(let element), .value(.set(let members))):
            return hasConfiguredCollectionMembers(members, of: element)
        case (.array(let element), .value(.tuple(let members))):
            return hasConfiguredCollectionMembers(members, of: element)
        case (.controlLocation, .controlLocation(let id)):
            guard layout.programCounterID() != nil, let location = layout.controlLocation(id) else { return false }
            switch location.owner {
            case .sequential:
                return true
            case .generated(let algorithm, let purpose):
                let done = CompilerControlSymbol.done.rawValue
                return purpose == done && location.sourceName == done
                    && layout.controlLocations.contains { $0.owner == .sequential(algorithm: algorithm) }
            default:
                return false
            }
        case (.named(let name), .value(.integer(let value))):
            return isConfiguredScalar(type) && enums.domains[name]?.contains(.integer(value)) == true
        default: return false
        }
    }

    private func hasConfiguredCollectionMembers(_ members: some Sequence<CompiledValue>, of type: CompiledValueType) -> Bool {
        switch type {
        case .int: members.allSatisfy { if case .integer = $0 { true } else { false } }
        case .bool: members.allSatisfy { if case .boolean = $0 { true } else { false } }
        default: false
        }
    }

    private func isConfiguredLiteralSet(_ expression: IRExpr, element: CompiledValueType) -> Bool {
        expression.operation == .setLiteral && expression.resultType == .set(element)
            && expression.children.allSatisfy { hasConfiguredLiteral($0, type: element) }
    }

    private func isConfiguredIntegerParameterDomain(_ domain: IRExpr) -> Bool {
        guard domain.resultType == .set(.int) else { return false }
        if case .value(.set(let members)) = domain.operation {
            return domain.children.isEmpty && members.allSatisfy {
                if case .integer = $0 { return true }
                return false
            }
        }
        if isConfiguredLiteralSet(domain, element: .int) { return true }
        return domain.operation == .integerRange
            && domain.children.count == 2 && domain.children.allSatisfy { hasConfiguredLiteral($0, type: .int) }
    }

    private static func isWideLiteral(_ expression: IRExpr) -> Bool {
        guard case .value(let value) = expression.operation else { return false }
        return containsWideInteger(value)
    }

    private static func containsWideInteger(_ value: CompiledValue) -> Bool {
        switch value {
        case .integer(let integer): Int32(exactly: integer) == nil
        case .set(let members): members.contains(where: containsWideInteger)
        case .tuple(let members): members.contains(where: containsWideInteger)
        default: false
        }
    }

    private func supportsConfiguredAction(_ root: IRAction, needsWide: inout Bool,
                                          extendedArithmetic: inout Set<CompiledOperation>) -> Bool {
        var pending = [root]
        while let node = pending.popLast() {
            switch node {
            case .assign(let target, let rhs):
                guard variableTypes[target] == rhs.resultType,
                      supportsConfiguredExpression(rhs, allowsArithmetic: true, needsWide: &needsWide,
                          extendedArithmetic: &extendedArithmetic) else { return false }
            case .unchanged(let target):
                guard isConfiguredStorage(variableTypes[target])
                      || (target == layout.programCounterID() && variableTypes[target] == .controlLocation)
                else { return false }
            case .define(let definition, let value, let body):
                guard isConfiguredStorage(value.resultType), bindingTypes[definition.binder] == value.resultType,
                      supportsConfiguredExpression(value, allowsArithmetic: true, needsWide: &needsWide,
                          extendedArithmetic: &extendedArithmetic) else { return false }
                pending.append(body)
            case .guard_(let condition):
                guard condition.resultType == .bool,
                      supportsConfiguredExpression(condition, allowsArithmetic: false, needsWide: &needsWide,
                          extendedArithmetic: &extendedArithmetic) else { return false }
            case .ifElse(let condition, let yes, let no):
                guard condition.resultType == .bool,
                      supportsConfiguredExpression(condition, allowsArithmetic: false, needsWide: &needsWide,
                          extendedArithmetic: &extendedArithmetic) else { return false }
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
        _ root: IRExpr, allowsArithmetic: Bool, needsWide: inout Bool,
        extendedArithmetic: inout Set<CompiledOperation>
    ) -> Bool {
        var pending = [(root, allowsArithmetic)]
        while let (node, canCompute) = pending.popLast() {
            let type = node.resultType
            let children = node.children
            if type == .controlLocation {
                switch node.operation {
                case .controlLocation:
                    guard hasConfiguredLiteral(node, type: type) else { return false }
                case .stateVariable(let id):
                    guard children.isEmpty, id == layout.programCounterID(),
                          variableTypes[id] == .controlLocation else { return false }
                default:
                    return false
                }
                continue
            }
            guard isConfiguredStorage(type) else { return false }
            switch node.operation {
            case .setLiteral:
                guard case .set(let member) = type, children.allSatisfy({ $0.resultType == member }) else { return false }
            case .tupleLiteral:
                guard case .array(let member) = type, children.allSatisfy({ $0.resultType == member }) else { return false }
            case .union, .intersection, .setDifference:
                guard case .set = type, children.map(\.resultType) == [type, type] else { return false }
            case .tupleAppend:
                guard case .array(let member) = type, children.map(\.resultType) == [type, member] else { return false }
            case .value:
                guard hasConfiguredLiteral(node, type: type) else { return false }
                if Self.isWideLiteral(node) { needsWide = true }
            case .stateVariable(let id):
                guard children.isEmpty, variableTypes[id] == type else { return false }
            case .boundValue(let id):
                guard children.isEmpty, bindingTypes[id] == type else { return false }
            case .convert:
                guard let read = integerReadComputation(node), isConfiguredScalar(read.resultType) else { return false }
            case .add, .subtract, .multiply:
                guard canCompute, type == .int, children.map(\.resultType) == [.int, .int] else { return false }
                // Even small operands can cross the TLC limit after repeated writes.
                needsWide = true
                if node.operation != .add { extendedArithmetic.insert(node.operation) }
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
            case .letValue(let binder, _):
                guard children.count == 2, bindingTypes[binder] == children[0].resultType,
                      children[1].resultType == type else { return false }
                // Fallible sites inside a scalar LET need a scope-aware failure route.
                pending.append(contentsOf: children.map { ($0, false) })
                continue
            case .in:
                guard type == .bool, children.count == 2,
                      isConfiguredScalar(children[0].resultType),
                      isConfiguredLiteralSet(children[1], element: children[0].resultType) else { return false }
                if children[1].children.contains(where: Self.isWideLiteral) { needsWide = true }
                pending.append((children[0], canCompute))
                continue
            default:
                return false
            }
            pending.append(contentsOf: children.map { ($0, canCompute) })
        }
        return true
    }
}
