package enum AlgorithmAssignmentTargetPolicy {
    case preserve
    case replaceWhenVariable
    case reject(AlgorithmDiagnosticCode)
}

extension AlgorithmStatementModel {
    package func replacingProcessLocalFamily(
        named name: String,
        with replacement: StateExpr
    ) -> AlgorithmStatementModel {
        mappingExpressions(avoidingCaptureOf: replacement) {
            $0.replacingProcessLocalFamily(named: name, with: replacement)
        }
    }

    package func replacingCurrentProcess(with replacement: StateExpr) -> AlgorithmStatementModel {
        mappingExpressions(avoidingCaptureOf: replacement) { $0.replacingCurrentProcess(with: replacement) }
    }

    package func mappingExpressions(_ transform: (StateExpr) -> StateExpr) -> AlgorithmStatementModel {
        mappingExpressions(avoidingCaptureOf: nil, transform)
    }

    private func mappingExpressions(
        avoidingCaptureOf replacement: StateExpr?,
        _ transform: (StateExpr) -> StateExpr
    ) -> AlgorithmStatementModel {
        func expression(_ value: StateExpr) -> StateExpr { transform(value) }

        func target(_ value: AlgorithmLValueModel) -> AlgorithmLValueModel {
            switch value {
            case .root:
                value
            case .function(let base, let key):
                .function(base: target(base), key: expression(key))
            case .element(let base, let index):
                .element(base: target(base), index: expression(index))
            case .field(let base, let name): .field(target(base), name)
            }
        }

        func scopedBody(
            variable: String,
            body: [AlgorithmStatementModel]
        ) -> (variable: String, body: [AlgorithmStatementModel]) {
            guard let replacement, replacement.freeVariableNames.contains(variable) else {
                return (variable, body.map { $0.mappingExpressions(avoidingCaptureOf: replacement, transform) })
            }
            let fresh = StateExpr.freshBoundName(
                variable,
                avoiding: body.algorithmScopeNames
                    .union(replacement.freeVariableNames)
                    .union([variable])
            )
            let renamed = body.map {
                $0.substitutingVariable(
                    variable,
                    with: .variable(fresh),
                    assignmentTargets: .replaceWhenVariable
                )
            }
            return (fresh, renamed.map { $0.mappingExpressions(avoidingCaptureOf: replacement, transform) })
        }

        return switch self {
        case .rejected, .goto, .return, .stop, .skip:
            self
        case .when(let value, let offset, let observesCapacity):
            .when(expression(value), armOffset: offset, observesQueueCapacity: observesCapacity)
        case .assert(let value):
            .assert(expression(value))
        case .set(let originalTarget, let value):
            .set(target: target(originalTarget), value: expression(value))
        case .parallel(let assignments):
            .parallel(assignments.map { .init(target: target($0.target), value: expression($0.value)) })
        case .letBinding(let definition, let value, let body):
            { () -> AlgorithmStatementModel in
                let scoped = scopedBody(variable: definition.name, body: body)
                return .letBinding(variable: definition.renamingBinder(to: scoped.variable), value: expression(value), scoped.body)
            }()
        case .with(let variable, let source, let body):
            { () -> AlgorithmStatementModel in
                let scoped = scopedBody(variable: variable, body: body)
                return .with(variable: scoped.variable, source: expression(source), scoped.body)
            }()
        case .ifElse(let condition, let then, let otherwise):
            .ifElse(
                expression(condition),
                then.map { $0.mappingExpressions(avoidingCaptureOf: replacement, transform) },
                otherwise.map { $0.mappingExpressions(avoidingCaptureOf: replacement, transform) }
            )
        case .either(let first, let second):
            .either(
                first.map { $0.mappingExpressions(avoidingCaptureOf: replacement, transform) },
                second.map { $0.mappingExpressions(avoidingCaptureOf: replacement, transform) }
            )
        case .choose(let variable, let domain, let body):
            { () -> AlgorithmStatementModel in
                let scoped = scopedBody(variable: variable, body: body)
                return .choose(variable: scoped.variable, domain: expression(domain), scoped.body)
            }()
        case .call(let target, let arguments):
            .call(target: target, arguments: arguments.map(expression))
        }
    }

    package static func expandingStatementMacro(
        _ statements: [Self], parameters: [String], arguments: [StateExpr]
    ) -> [Self] {
        let replacements = Dictionary(uniqueKeysWithValues: zip(parameters, arguments))
        return statements.map { $0.substitutingVariables(replacements, assignmentTargets: .reject(.statementMacroAssignmentTarget)) }
    }

    package func substitutingVariable(
        _ name: String,
        with replacement: StateExpr,
        assignmentTargets: AlgorithmAssignmentTargetPolicy
    ) -> AlgorithmStatementModel {
        substitutingVariables([name: replacement], assignmentTargets: assignmentTargets)
    }

    package func substitutingVariables(
        _ replacements: [String: StateExpr],
        assignmentTargets: AlgorithmAssignmentTargetPolicy
    ) -> AlgorithmStatementModel {
        guard !replacements.isEmpty else { return self }
        func expression(_ value: StateExpr) -> StateExpr {
            StateExpr.substituteVariables(replacements, in: value)
        }

        func substitutedRoot(_ root: String) -> String? {
            guard let replacement = replacements[root] else { return root }
            switch assignmentTargets {
            case .preserve:
                return root
            case .replaceWhenVariable:
                guard case .variable(let replacementRoot) = replacement else { return root }
                return replacementRoot
            case .reject:
                guard case .variable(let replacementRoot) = replacement else { return nil }
                return replacementRoot
            }
        }

        func target(_ value: AlgorithmLValueModel) -> AlgorithmLValueModel? {
            switch value {
            case .root(let targetRoot):
                return substitutedRoot(targetRoot).map(AlgorithmLValueModel.root)
            case .function(let base, let key):
                return target(base).map { .function(base: $0, key: expression(key)) }
            case .element(let base, let index):
                return target(base).map { .element(base: $0, index: expression(index)) }
            case .field(let base, let name): return target(base).map { .field($0, name) }
            }
        }

        func scopedBody(
            variable: String,
            body: [AlgorithmStatementModel]
        ) -> (variable: String, body: [AlgorithmStatementModel]) {
            let scoped = replacements.filter { $0.key != variable }
            guard !scoped.isEmpty else { return (variable, body) }
            let freeVariables = Set(scoped.values.flatMap(\.freeVariableNames))
            guard freeVariables.contains(variable) else {
                return (variable, body.map { $0.substitutingVariables(scoped, assignmentTargets: assignmentTargets) })
            }
            let fresh = StateExpr.freshBoundName(variable, avoiding: body.algorithmScopeNames
                .union(freeVariables).union(scoped.keys).union([variable]))
            let renamed = body.map {
                $0.substitutingVariable(variable, with: .variable(fresh), assignmentTargets: .replaceWhenVariable)
            }
            return (fresh, renamed.map { $0.substitutingVariables(scoped, assignmentTargets: assignmentTargets) })
        }

        switch self {
        case .rejected, .goto, .return, .stop, .skip:
            return self
        case .when(let value, let offset, let observesCapacity):
            return .when(expression(value), armOffset: offset, observesQueueCapacity: observesCapacity)
        case .assert(let value):
            return .assert(expression(value))
        case .set(let originalTarget, let value):
            guard let substitutedTarget = target(originalTarget) else {
                guard case .reject(let diagnostic) = assignmentTargets else {
                    return self
                }
                return .rejected(diagnostic)
            }
            return .set(target: substitutedTarget, value: expression(value))
        case .parallel(let assignments):
            var substituted: [AlgorithmAssignmentModel] = []
            for assignment in assignments {
                guard let substitutedTarget = target(assignment.target) else {
                    guard case .reject(let diagnostic) = assignmentTargets else { continue }
                    return .rejected(diagnostic)
                }
                substituted.append(.init(target: substitutedTarget, value: expression(assignment.value)))
            }
            return .parallel(substituted)
        case .letBinding(let definition, let value, let body):
            let scoped = scopedBody(variable: definition.name, body: body)
            switch definition {
            case .local:
                return .letBinding(variable: .local(scoped.variable), value: expression(value), scoped.body)
            case .write(_, let target):
                guard let target = substitutedRoot(target) else {
                    if case .reject(let diagnostic) = assignmentTargets { return .rejected(diagnostic) }
                    return self
                }
                return .letBinding(variable: .write(scoped.variable, target: target), value: expression(value), scoped.body)
            }
        case .with(let variable, let source, let body):
            let scoped = scopedBody(variable: variable, body: body)
            return .with(variable: scoped.variable, source: expression(source), scoped.body)
        case .ifElse(let condition, let then, let otherwise):
            return .ifElse(
                expression(condition),
                then.map { $0.substitutingVariables(replacements, assignmentTargets: assignmentTargets) },
                otherwise.map { $0.substitutingVariables(replacements, assignmentTargets: assignmentTargets) }
            )
        case .either(let first, let second):
            return .either(
                first.map { $0.substitutingVariables(replacements, assignmentTargets: assignmentTargets) },
                second.map { $0.substitutingVariables(replacements, assignmentTargets: assignmentTargets) }
            )
        case .choose(let variable, let domain, let body):
            let scoped = scopedBody(variable: variable, body: body)
            return .choose(variable: scoped.variable, domain: expression(domain), scoped.body)
        case .call(let target, let arguments):
            return .call(target: target, arguments: arguments.map(expression))
        }
    }
}

extension Array where Element == AlgorithmStatementModel {
    package var algorithmScopeNames: Set<String> {
        reduce(into: []) { names, statement in
            switch statement {
            case .when(let value, _, _), .assert(let value):
                names.formUnion(value.freeVariableNames)
            case .set(let target, let value):
                names.insert(target.root)
                names.formUnion(value.freeVariableNames)
                names.formUnion(target.expression.freeVariableNames)
            case .parallel(let assignments):
                for assignment in assignments {
                    names.insert(assignment.target.root)
                    names.formUnion(assignment.value.freeVariableNames)
                    names.formUnion(assignment.target.expression.freeVariableNames)
                }
            case .letBinding(let definition, let value, let body):
                names.insert(definition.name)
                if let target = definition.writeTarget { names.insert(target) }
                names.formUnion(value.freeVariableNames)
                names.formUnion(body.algorithmScopeNames)
            case .with(let variable, let source, let body):
                names.insert(variable)
                names.formUnion(source.freeVariableNames)
                names.formUnion(body.algorithmScopeNames)
            case .choose(let variable, let domain, let body):
                names.insert(variable)
                names.formUnion(domain.freeVariableNames)
                names.formUnion(body.algorithmScopeNames)
            case .ifElse(let condition, let then, let otherwise):
                names.formUnion(condition.freeVariableNames)
                names.formUnion(then.algorithmScopeNames)
                names.formUnion(otherwise.algorithmScopeNames)
            case .either(let then, let otherwise):
                names.formUnion(then.algorithmScopeNames)
                names.formUnion(otherwise.algorithmScopeNames)
            case .call(_, let arguments):
                arguments.forEach { names.formUnion($0.freeVariableNames) }
            case .rejected, .goto, .return, .stop, .skip:
                break
            }
        }
    }
}
