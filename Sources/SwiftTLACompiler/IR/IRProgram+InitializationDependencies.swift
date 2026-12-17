import SwiftTLA
private struct InitializationReadEffect: Equatable {
    var variables: Set<VariableID> = []
    var binders: Set<BinderID> = []
    var requiresCompleteState = false
    var hasIndependentReadSet = false

    mutating func formUnion(_ other: Self) {
        variables.formUnion(other.variables)
        binders.formUnion(other.binders)
        requiresCompleteState = requiresCompleteState || other.requiresCompleteState
        hasIndependentReadSet = hasIndependentReadSet && other.hasIndependentReadSet
    }
}

extension IRProgram {
    func validateInitializationDependencies() throws {
        var functionEffects = Array(repeating: InitializationReadEffect(), count: functions.count)
        var changed = true
        while changed {
            changed = false
            for (index, function) in functions.enumerated() {
                var effect = try initializationReadEffect(function.body, functionEffects: functionEffects)
                if let guardExpression = function.domainGuard {
                    effect.formUnion(try initializationReadEffect(guardExpression, functionEffects: functionEffects))
                }
                if effect != functionEffects[index] {
                    functionEffects[index] = effect
                    changed = true
                }
            }
        }

        // Variables are numbered from one: the declared ones in declaration order, then any other one the
        // plan names. The generated machine certifies the plan over the numbers.
        var effects: [(variable: VariableID, effect: InitializationReadEffect)] = []
        var malformed: (any Error)?
        for entry in behavior.initializations {
            let expression: IRExpr
            switch entry.initialization {
            case .value(let value), .memberOf(let value): expression = value
            }
            do {
                effects.append((entry.variable, try initializationReadEffect(expression, functionEffects: functionEffects)))
            } catch {
                malformed = error
                break
            }
        }
        var numbers = Dictionary(layout.variables.enumerated().map { ($1.id, $0 + 1) }) { first, _ in first }
        let named = effects.flatMap { [$0.variable] + $0.effect.variables }
        for variable in Set(named.filter { numbers[$0] == nil }).sorted(by: { $0.ordinal < $1.ordinal }) {
            numbers[variable] = numbers.count + 1
        }
        let declared = layout.variables.count
        let numbered = effects.map { variable, effect in
            (variable: numbers[variable] ?? 0, reads: effect.variables.compactMap { numbers[$0] }.sorted(),
             complete: effect.requiresCompleteState, independent: effect.hasIndependentReadSet)
        }
        let certificate = try InitializationCertificate.run(
            .init(count: numbers.count, declared: declared, entries: numbered))
        func name(_ number: Int) -> String {
            number >= 1 && number <= declared ? layout.variables[number - 1].declaration.name : "unknown"
        }
        let entry = certificate.offendingEntry
        switch certificate.reason {
        case 1:
            throw CompilationDiagnostic(code: .actionEnablednessInInitializer, stage: .validation,
                path: "variables.\(name(numbered[entry - 1].variable)).initialization",
                expected: "an initializer independent of complete-state checking",
                actual: "the resolved initializer reads checking state or action enabledness",
                nextSafeAction: "Initialize from values and previously initialized variables.")
        case 2:
            let missing = numbered[entry - 1].reads.filter { certificate.position[$0 - 1] == 0 && $0 <= declared }
                .map(name).sorted()
            throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .validation,
                path: "variables.\(name(numbered[entry - 1].variable)).initialization",
                expected: "a unique initializer reading only previously initialized variables",
                actual: "unavailable variables \(missing.joined(separator: ", "))",
                nextSafeAction: "Report this compiler dependency-ordering failure.")
        default:
            break
        }
        // An initializer the certificate could not read fails after the entries before it were admitted.
        if let malformed { throw malformed }
        switch certificate.reason {
        case 3:
            throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .validation,
                path: "variables.initializations",
                expected: "one initializer for every state variable",
                actual: "the resolved initialization plan omits a state variable",
                nextSafeAction: "Report this compiler initialization-plan failure.")
        case 4:
            throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .validation,
                path: "variables.\(name(numbered[entry - 1].variable)).initialization",
                expected: "the first ready variable in declaration order",
                actual: "the initializer precedes ready variable \(name(certificate.offender))",
                nextSafeAction: "Report this compiler dependency-ordering failure.")
        default:
            break
        }
    }

    private func initializationReadEffect(
        _ root: IRExpr,
        functionEffects: [InitializationReadEffect]
    ) throws -> InitializationReadEffect {
        var pending: [(expression: IRExpr, expanded: Bool)] = [(root, false)]
        var results: [InitializationReadEffect] = []
        while let task = pending.popLast() {
            let expression = task.expression
            if !task.expanded {
                pending.append((expression, true))
                pending.append(contentsOf: expression.children.reversed().map { ($0, false) })
                continue
            }
            let children = Array(results.suffix(expression.children.count))
            results.removeLast(expression.children.count)
            var effect = InitializationReadEffect()
            switch expression.operation {
            case .stateVariable(let variable):
                effect.variables.insert(variable)
            case .boundValue(let binder):
                effect.binders.insert(binder)
            case .enabledAction, .checkingRegister, .setCheckingRegister, .checkingLevel, .checkingDiameter,
                 .nextState, .stutteringStep:
                effect.requiresCompleteState = true
            case .letValue(let binder, let eager):
                guard children.count == 2 else { throw CompiledEvaluationError.unresolvedOperator }
                effect = children[1]
                let isRead = effect.binders.remove(binder) != nil
                if eager || isRead { effect.formUnion(children[0]) }
            case .variantSwitch(let arms):
                // An arm's bound payload values are reads of the subject.
                guard children.count == arms.count + 1 else { throw CompiledEvaluationError.unresolvedOperator }
                for (arm, body) in zip(arms, children.dropFirst()) {
                    var armEffect = body
                    armEffect.binders.subtract(arm.binders.compactMap { $0 })
                    effect.formUnion(armEffect)
                }
                effect.formUnion(children[0])
            case .call(let id):
                guard functions.indices.contains(id.ordinal) else { throw CompiledEvaluationError.unresolvedOperator }
                let function = functions[id.ordinal]
                let parameters = function.parameters
                guard children.count == parameters.count else { throw CompiledEvaluationError.unresolvedOperator }
                effect = functionEffects[id.ordinal]
                let demanded = effect.binders
                effect.binders.subtract(parameters.map(\.binder))
                for (index, pair) in zip(parameters, children).enumerated()
                    where index < function.eagerArgumentCount || demanded.contains(pair.0.binder) {
                    effect.formUnion(pair.1)
                }
            case .operatorReference, .operatorApplication, .checkedCall, .letIn:
                throw CompiledEvaluationError.unresolvedOperator
            default:
                children.forEach { effect.formUnion($0) }
            }
            // shortcut: certify ordered Int/domain constructors; extend with independent read rules for other families.
            switch (expression.operation, expression.resultType) {
            case (.value(.integer), .int), (.stateVariable, .int), (.controlLocation, .controlLocation),
                 (.integerSet, .set(.int)):
                effect.hasIndependentReadSet = children.isEmpty
            case (.add, .int), (.equal, .bool), (.integerRange, .set(.int)):
                effect.hasIndependentReadSet = children.count == 2
                    && expression.children.allSatisfy { $0.resultType == .int }
                    && children.allSatisfy(\.hasIndependentReadSet)
            case (.setLiteral, .set(.int)):
                effect.hasIndependentReadSet = expression.children.allSatisfy { $0.resultType == .int }
                    && children.allSatisfy(\.hasIndependentReadSet)
            case (.ifThenElse, .set(.int)):
                effect.hasIndependentReadSet = children.count == 3
                    && expression.children[0].resultType == .bool
                    && expression.children[1].resultType == .set(.int)
                    && expression.children[2].resultType == .set(.int)
                    && children.allSatisfy(\.hasIndependentReadSet)
            default:
                effect.hasIndependentReadSet = false
            }
            results.append(effect)
        }
        guard results.count == 1 else { throw CompiledEvaluationError.unresolvedOperator }
        return results[0]
    }
}
