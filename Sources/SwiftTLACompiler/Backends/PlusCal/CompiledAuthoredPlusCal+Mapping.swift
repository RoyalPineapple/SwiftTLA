import SwiftTLA
extension CompiledAuthoredPlusCalAlgorithmPlan {
    func selecting(_ profile: CompiledFairnessProfile, program: IRProgram) -> Self {
        let excludedNames = Set(profile.excludedActions.map { program[$0].declaration.name })
        let locationNames = Dictionary(uniqueKeysWithValues: program.layout.controlLocations.map { ($0.id, $0.sourceName) })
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
        let statements = try CompiledAuthoredPlusCalStatement.traverse(
            statements, scope: scope, mode: mode, observe: observe, expression: expression)
        let condition = try loopCondition.map { try expression($0, scope, .condition) }
        return mode.assemble(self) { .init(label: label, statements: statements, loopCondition: condition) }
    }
}

extension CompiledAuthoredPlusCalStatement {
    /// The rebuild cases hold a statement's own parts and the size of each body until the bodies are rewritten.
    private enum TraversalWork {
        case visit(CompiledAuthoredPlusCalStatement, IRStructuralScope)
        case letBinding(BinderID, IRExpr, count: Int)
        case with(BinderID, IRExpr, count: Int)
        case ifElse(IRExpr, yes: Int, no: Int)
        case either(first: Int, second: Int)
    }

    fileprivate static func traverse(
        _ statements: [Self], scope: IRStructuralScope, mode: IRStructuralMode,
        observe: IRStructuralObserver, expression: IRStructuralExpression
    ) rethrows -> [Self] {
        var pending: [TraversalWork] = []
        schedule(statements, scope, on: &pending)
        var results: [Self] = []
        while let work = pending.popLast() {
            switch work {
            case .visit(let statement, let scope):
                let leaf = try statement.visit(
                    scope: scope, mode: mode, observe: observe, expression: expression, pending: &pending)
                if mode == .rewrite, let leaf { results.append(leaf) }
            case .letBinding(let binder, let value, let count):
                let body = takeLast(count, from: &results)
                results.append(.letBinding(variable: binder, value: value, body))
            case .with(let binder, let domain, let count):
                let body = takeLast(count, from: &results)
                results.append(.with(variable: binder, source: domain, body))
            case .ifElse(let condition, let yesCount, let noCount):
                let no = takeLast(noCount, from: &results)
                let yes = takeLast(yesCount, from: &results)
                results.append(.ifElse(condition, yes, no))
            case .either(let firstCount, let secondCount):
                let second = takeLast(secondCount, from: &results)
                let first = takeLast(firstCount, from: &results)
                results.append(.either(first, second))
            }
        }
        return mode == .read ? statements : results
    }

    private static func schedule(
        _ statements: [Self], _ scope: IRStructuralScope, on pending: inout [TraversalWork]
    ) {
        for statement in statements.reversed() { pending.append(.visit(statement, scope)) }
    }

    private static func takeLast(_ count: Int, from results: inout [Self]) -> [Self] {
        let body = Array(results.suffix(count))
        results.removeLast(count)
        return body
    }

    /// Visits this statement's own parts. Returns the visited leaf, or schedules the bodies and, for a rewrite, the rebuild.
    private func visit(
        scope: IRStructuralScope, mode: IRStructuralMode,
        observe: IRStructuralObserver, expression: IRStructuralExpression,
        pending: inout [TraversalWork]
    ) rethrows -> Self? {
        switch self {
        case .when(let condition):
            return .when(try expression(condition, scope, .condition))
        case .assert(let condition):
            return .assert(try expression(condition, scope, .condition))
        case .set(let target, let value):
            let write = try CompiledAuthoredPlusCalAssignment(target: target, value: value)
                .traverse(scope: scope, mode: mode, observe: observe, expression: expression)
            return .set(target: write.target, value: write.value)
        case .parallel(let assignments):
            return .parallel(try mode.map(assignments) {
                try $0.traverse(scope: scope, mode: mode, observe: observe, expression: expression)
            })
        case .letBinding(let binder, let value, let body):
            let updated = try expression(value, scope, .value)
            if mode == .rewrite { pending.append(.letBinding(binder, updated, count: body.count)) }
            Self.schedule(body, scope.binding(binder), on: &pending)
        case .with(let binder, let domain, let body):
            let updated = try expression(domain, scope, .domain)
            if mode == .rewrite { pending.append(.with(binder, updated, count: body.count)) }
            Self.schedule(body, scope.binding(binder), on: &pending)
        case .ifElse(let condition, let yes, let no):
            let updated = try expression(condition, scope, .condition)
            if mode == .rewrite { pending.append(.ifElse(updated, yes: yes.count, no: no.count)) }
            Self.schedule(no, scope, on: &pending)
            Self.schedule(yes, scope, on: &pending)
        case .either(let first, let second):
            if mode == .rewrite { pending.append(.either(first: first.count, second: second.count)) }
            Self.schedule(second, scope, on: &pending)
            Self.schedule(first, scope, on: &pending)
        case .goto(let target):
            try observe(.plusCalTransfer(target), scope)
            return self
        case .call(let target, let arguments):
            try observe(.plusCalCall(target, argumentCount: arguments.count), scope)
            return .call(target: target, arguments: try mode.map(arguments) { try expression($0, scope, .argument) })
        case .return, .skip:
            return self
        }
        return nil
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
