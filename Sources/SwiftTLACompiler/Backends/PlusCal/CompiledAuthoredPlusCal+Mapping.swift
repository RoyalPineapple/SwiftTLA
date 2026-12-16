import SwiftTLA
extension CompiledAuthoredPlusCalAlgorithmPlan {
    func selecting(_ profile: CompiledFairnessProfile, layout: DeclTable) -> Self {
        let excludedNames = Set(profile.excludedActions.map { layout.actions[$0.ordinal].declaration.name })
        let locationNames = Dictionary(uniqueKeysWithValues: layout.controlLocations.map { ($0.id, $0.sourceName) })
        return .init(algorithmName: algorithmName, name: name, sequentialFairness: sequentialFairness, shared: shared,
            procedures: procedures, processes: processes.map { process in
                let excluded = Set(process.steps.compactMap { step -> ControlLocationID? in
                    guard let name = locationNames[step.label], excludedNames.contains(name) else { return nil }
                    return step.label
                })
                return .init(name: process.name, binder: process.binder, swiftType: process.swiftType,
                    fixedID: process.fixedID, domain: process.domain, fairness: process.fairness,
                    fairnessExcludedSteps: process.fairnessExcludedSteps.union(excluded),
                    locals: process.locals, steps: process.steps)
            }, sequentialSteps: sequentialSteps, properties: properties,
            translatorOwnedPropertyNames: translatorOwnedPropertyNames)
    }

    func map(_ transform: (IRExpr) throws -> IRExpr) rethrows -> Self {
        try traverse(mode: .rewrite, observe: { _, _ in }) { expression, _, _ in
            try transform(expression)
        }
    }

    func traverse(
        mode: IRStructuralMode, observe: IRStructuralObserver, expression: IRStructuralExpression
    ) rethrows -> Self {
        let shared = try mode.map(shared) { try $0.traverse(scope: .init(), mode: mode, expression: expression) }
        let procedures = try mode.map(procedures) { procedure in
            let scope = IRStructuralScope(.procedure(procedure.id)).binding(procedure.parameters)
            try observe(.plusCalProcedure(procedure.id), scope)
            let locals = try mode.map(procedure.locals) { try $0.traverse(scope: scope, mode: mode, expression: expression) }
            let steps = try mode.map(procedure.steps) { try $0.traverse(scope: scope, mode: mode, observe: observe, expression: expression) }
            return mode.assemble(procedure) {
                .init(id: procedure.id, parameters: procedure.parameters, parameterVariables: procedure.parameterVariables,
                    locals: locals, steps: steps)
            }
        }
        var processIndex = 0
        let processes = try mode.map(processes) { process in
            let scope = IRStructuralScope(.process(processIndex))
            processIndex += 1
            let fixedID = try process.fixedID.map { try expression($0, scope, .value) }
            let domain = try expression(process.domain, scope, .domain)
            let bodyScope = scope.binding(process.binder)
            let locals = try mode.map(process.locals) { try $0.traverse(scope: bodyScope, mode: mode, expression: expression) }
            let steps = try mode.map(process.steps) { try $0.traverse(scope: bodyScope, mode: mode, observe: observe, expression: expression) }
            return mode.assemble(process) {
                .init(name: process.name, binder: process.binder, swiftType: process.swiftType,
                    fixedID: fixedID, domain: domain, fairness: process.fairness, fairnessExcludedSteps: process.fairnessExcludedSteps,
                    locals: locals, steps: steps)
            }
        }
        let sequential = try mode.map(sequentialSteps) {
            try $0.traverse(scope: .init(.sequential), mode: mode, observe: observe, expression: expression)
        }
        return mode.assemble(self) {
            .init(algorithmName: algorithmName, name: name, sequentialFairness: sequentialFairness,
                shared: shared, procedures: procedures, processes: processes, sequentialSteps: sequential,
                properties: properties, translatorOwnedPropertyNames: translatorOwnedPropertyNames)
        }
    }
}

extension CompiledAuthoredPlusCalState {
    fileprivate func traverse(
        scope: IRStructuralScope, mode: IRStructuralMode, expression: IRStructuralExpression
    ) rethrows -> Self {
        switch initialization {
        case .expression(let value):
            let value = try expression(value, scope, .initializer)
            return mode.assemble(self) { .init(variable: variable, initialization: .expression(value)) }
        case .memberOf(let value):
            let domain = try expression(value, scope, .domain)
            return mode.assemble(self) { .init(variable: variable, initialization: .memberOf(domain)) }
        }
    }
}

extension CompiledAuthoredPlusCalStep {
    fileprivate func traverse(
        scope: IRStructuralScope, mode: IRStructuralMode,
        observe: IRStructuralObserver, expression: IRStructuralExpression
    ) rethrows -> Self {
        try observe(.plusCalStep(label), scope)
        let statements = try IRStructuralChildren<CompiledAuthoredPlusCalStatement>.walk(statements, scope: scope, mode: mode) {
            try $0.traverse(scope: $1, mode: mode, observe: observe, expression: expression)
        }
        let condition = try loopCondition.map { try expression($0, scope, .condition) }
        return mode.assemble(self) { .init(label: label, statements: statements, loopCondition: condition) }
    }
}

extension CompiledAuthoredPlusCalStatement {
    fileprivate func traverse(
        scope: IRStructuralScope, mode: IRStructuralMode,
        observe: IRStructuralObserver, expression: IRStructuralExpression
    ) rethrows -> IRStructuralChildren<Self> {
        switch self {
        case .when(let condition):
            let updated = try expression(condition, scope, .condition)
            return .leaf { .when(updated) }
        case .assert(let condition):
            let updated = try expression(condition, scope, .condition)
            return .leaf { .assert(updated) }
        case .set(let target, let value):
            let write = try CompiledAuthoredPlusCalAssignment(target: target, value: value)
                .traverse(scope: scope, mode: mode, observe: observe, expression: expression)
            return .leaf { .set(target: write.target, value: write.value) }
        case .parallel(let assignments):
            let writes = try mode.map(assignments) {
                try $0.traverse(scope: scope, mode: mode, observe: observe, expression: expression)
            }
            return .leaf { .parallel(writes) }
        case .letBinding(let binder, let value, let body):
            let updated = try expression(value, scope, .value)
            return .branch(body, scope.binding(binder)) { .letBinding(variable: binder, value: updated, $0) }
        case .with(let binder, let domain, let body):
            let updated = try expression(domain, scope, .domain)
            return .branch(body, scope.binding(binder)) { .with(variable: binder, source: updated, $0) }
        case .ifElse(let condition, let yes, let no):
            let updated = try expression(condition, scope, .condition)
            return .branches(yes, no, scope) { .ifElse(updated, $0, $1) }
        case .either(let first, let second):
            return .branches(first, second, scope) { .either($0, $1) }
        case .goto(let target):
            try observe(.plusCalTransfer(target), scope)
            return .leaf { self }
        case .call(let target, let arguments):
            try observe(.plusCalCall(target, argumentCount: arguments.count), scope)
            let arguments = try mode.map(arguments) { try expression($0, scope, .argument) }
            return .leaf { .call(target: target, arguments: arguments) }
        case .return, .skip:
            return .leaf { self }
        }
    }
}

extension CompiledAuthoredPlusCalAssignment {
    fileprivate func traverse(
        scope: IRStructuralScope, mode: IRStructuralMode,
        observe: IRStructuralObserver, expression: IRStructuralExpression
    ) rethrows -> Self {
        let path = target.path
        try observe(.plusCalDestination(path.root), scope)
        var location = CompiledAuthoredPlusCalLValue.root(path.root)
        for member in path.members {
            switch mode {
            case .read:
                if let index = member.index { _ = try expression(index, scope, .assignmentIndex) }
            case .rewrite:
                location = try member.appending(to: location) { try expression($0, scope, .assignmentIndex) }
            }
        }
        let value = try expression(value, scope, .assignmentValue(path.root))
        return mode.assemble(self) { .init(target: location, value: value) }
    }
}
