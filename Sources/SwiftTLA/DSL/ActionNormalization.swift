package enum ActionNormalization {
    private enum FrameCheckTask {
        case visit(ActionExpr)
        case conjunction
        case alternative
    }

    private enum CompletionTask {
        case visit([ActionExpr], Set<ActionTarget>)
        case prepend([ActionExpr])
        case disjoin
        case conditional(StateExpr)
        case existential(String, StateExpr)
        case definition(ActionDefinition, StateExpr)
    }

    package static func complete(_ action: ActionExpr, variables: [NamedVar]) -> ActionExpr {
        // A whole turn supplies its own frame. Keep an invalid nested turn
        // visible to verifyComplete even behind a disabled guard.
        let scope = action.frameScope
        if scope.containsTurn { return action }
        let targets = variables.map(actionTarget(for:))
        var unavailable = scope.names
        var tasks = [CompletionTask.visit([action], [])]
        var results: [ActionExpr] = []
        while let task = tasks.popLast() {
            switch task {
            case .visit(var pending, var defined):
                var prefix: [ActionExpr] = []
                var suspended = false
                func bind(_ name: String, _ body: ActionExpr, wrapping: (String) -> CompletionTask) {
                    let fresh = pending.contains { $0.scopeNames.contains(name) }
                        ? StateExpr.freshBoundName(name, avoiding: unavailable) : name
                    unavailable.insert(fresh)
                    let renamed = fresh == name ? body : body.substitutingVariable(name, with: .variable(fresh))
                    if !prefix.isEmpty { tasks.append(.prepend(prefix)) }
                    tasks.append(wrapping(fresh))
                    tasks.append(.visit(pending + [renamed], defined))
                }
                traversal: while let node = pending.popLast() {
                    switch node {
                    case .and(let left, let right):
                        pending.append(right)
                        pending.append(left)
                    case .assign(let target, _), .unchanged(let target):
                        defined.insert(target)
                        prefix.append(node)
                    case .authoredTurn, .guard_, .authoredGuard, .queueCapacityGuard:
                        prefix.append(node)
                        if node.isDisabledGuard {
                            results.append(combine(prefix, with: ActionExpr.and)!)
                            suspended = true
                            break traversal
                        }
                    case .or(let left, let right), .ifElse(_, let left, let right):
                        if !prefix.isEmpty { tasks.append(.prepend(prefix)) }
                        if case .ifElse(let condition, _, _) = node {
                            tasks.append(.conditional(condition))
                        } else {
                            tasks.append(.disjoin)
                        }
                        tasks.append(.visit(pending + [right], defined))
                        tasks.append(.visit(pending + [left], defined))
                        suspended = true
                        break traversal
                    case .existsAction(let binder, let domain, let body):
                        bind(binder, body) { .existential($0, domain) }
                        suspended = true
                        break traversal
                    case .define(let definition, let value, let body):
                        bind(definition.name, body) { .definition(definition.renamingBinder(to: $0), value) }
                        suspended = true
                        break traversal
                    }
                }
                if !suspended {
                    let frames = targets.filter { !defined.contains($0) }.map(ActionExpr.unchanged)
                    results.append(combine(prefix + frames, with: ActionExpr.and)!)
                }
            case .prepend(let prefix):
                results.append(combine(prefix + [results.removeLast()], with: ActionExpr.and)!)
            case .disjoin:
                let right = results.removeLast()
                let left = results.removeLast()
                results.append(.or(left, right))
            case .conditional(let condition):
                let no = results.removeLast()
                let yes = results.removeLast()
                results.append(.ifElse(condition, yes, no))
            case .existential(let binder, let domain):
                results.append(.existsAction(binder, domain, results.removeLast()))
            case .definition(let binder, let value):
                results.append(.define(binder, value, results.removeLast()))
            }
        }
        return results[0]
    }

    package static func verifyComplete(_ action: ActionExpr, variables: [NamedVar], at path: String) throws {
        if case .authoredTurn = action { return }
        var tasks = [FrameCheckTask.visit(action)]
        var guaranteed: [Set<ActionTarget>?] = []
        while let task = tasks.popLast() {
            switch task {
            case .visit(let expression):
                switch expression {
                case .authoredTurn:
                    throw CompilationDiagnostic(
                        code: .invalidFormalDeclaration, stage: .validation, path: path,
                        expected: "a complete authored process turn",
                        actual: "a process turn nested inside another action",
                        nextSafeAction: "Report this action-lowering defect before using the generated machine."
                    )
                case .assign(let target, _), .unchanged(let target):
                    guaranteed.append([target])
                case .guard_(.value(.bool(false))), .authoredGuard(.value(.bool(false)), _), .queueCapacityGuard(.value(.bool(false))):
                    guaranteed.append(nil)
                case .guard_, .authoredGuard, .queueCapacityGuard:
                    guaranteed.append([])
                case .existsAction(_, _, let body), .define(_, _, let body):
                    tasks.append(.visit(body))
                case .and(let lhs, let rhs):
                    tasks.append(.conjunction)
                    tasks.append(.visit(rhs))
                    tasks.append(.visit(lhs))
                case .or(let lhs, let rhs), .ifElse(_, let lhs, let rhs):
                    tasks.append(.alternative)
                    tasks.append(.visit(rhs))
                    tasks.append(.visit(lhs))
                }
            case .conjunction:
                let right = guaranteed.removeLast()
                let left = guaranteed.removeLast()
                guaranteed.append(left.flatMap { lhs in right.map { lhs.union($0) } })
            case .alternative:
                let right = guaranteed.removeLast()
                let left = guaranteed.removeLast()
                switch (left, right) {
                case (let lhs?, let rhs?): guaranteed.append(lhs.intersection(rhs))
                case (let only?, nil), (nil, let only?): guaranteed.append(only)
                case (nil, nil): guaranteed.append(nil)
                }
            }
        }
        guard guaranteed.count == 1 else {
            throw CompilationDiagnostic(
                code: .invalidFormalDeclaration, stage: .validation, path: path,
                expected: "one complete normalized action",
                actual: "action frame analysis did not produce one result",
                nextSafeAction: "Report this action-lowering defect; no generated output is safe to use."
            )
        }
        let expected = Set(variables.map(actionTarget(for:)))
        let missing = expected.subtracting(guaranteed[0] ?? expected)
        guard missing.isEmpty else {
            throw CompilationDiagnostic(
                code: .invalidFormalDeclaration, stage: .validation, path: path,
                expected: "every enabled action branch assigns or preserves each model variable",
                actual: "an enabled branch omits \(missing.count) model variable(s)",
                nextSafeAction: "Report this action-lowering defect; no generated output is safe to use."
            )
        }
    }

    private static func actionTarget(for variable: NamedVar) -> ActionTarget {
        switch variable.origin {
        case .programCounter:
            .programCounter
        case .procedureStack:
            .procedureStack
        case .source, .compiler:
            .named(variable.name)
        }
    }

    private enum BranchTask {
        case expression(ActionExpr)
        case concatenate
        case conjoin
        case wrapExistential(String, StateExpr)
        case wrapDefinition(ActionDefinition, StateExpr)
    }

    package static func branches(of action: ActionExpr) -> [ActionExpr] {
        branches(of: normalized(action)) { condition in
            if case .value(.bool(false)) = condition { return [] }
            return [.guard_(condition)]
        }
    }

    /// Identity comparison supplies guard expansion; executable normalization
    /// retains each Boolean guard's short-circuit evaluation.
    package static func branches(
        of action: ActionExpr,
        guardBranches: (StateExpr) -> [ActionExpr]
    ) -> [ActionExpr] {
        var tasks = [BranchTask.expression(action)]
        var branches: [[ActionExpr]] = []
        while let task = tasks.popLast() {
            switch task {
            case .expression(let expression):
                switch expression {
                case .or(let left, let right):
                    tasks.append(.concatenate)
                    tasks.append(.expression(right))
                    tasks.append(.expression(left))
                case .guard_(let condition), .authoredGuard(let condition, _), .queueCapacityGuard(let condition):
                    branches.append(guardBranches(condition))
                case .and(let left, let right):
                    tasks.append(.conjoin)
                    tasks.append(.expression(right))
                    tasks.append(.expression(left))
                case .ifElse(let condition, let then, let otherwise):
                    tasks.append(.concatenate)
                    tasks.append(.expression(.and(.guard_(.not(condition)), otherwise)))
                    tasks.append(.expression(.and(.guard_(condition), then)))
                case .existsAction(let variable, let set, let body):
                    tasks.append(.wrapExistential(variable, set))
                    tasks.append(.expression(body))
                case .define(let variable, let value, let body):
                    tasks.append(.wrapDefinition(variable, value))
                    tasks.append(.expression(body))
                default:
                    branches.append([expression])
                }
            case .concatenate:
                let right = branches.removeLast()
                let left = branches.removeLast()
                branches.append(left + right)
            case .conjoin:
                let right = branches.removeLast()
                let left = branches.removeLast()
                branches.append(left.flatMap { leftBranch in
                    right.map { rightBranch in .and(leftBranch, rightBranch) }
                })
            case .wrapExistential(let variable, let set):
                branches.append(branches.removeLast().map { .existsAction(variable, set, $0) })
            case .wrapDefinition(let variable, let value):
                branches.append(branches.removeLast().map { .define(variable, value, $0) })
            }
        }
        return branches[0]
    }

    private static func normalized(_ action: ActionExpr) -> ActionExpr {
        switch action {
        case .and:
            let terms = conjunctionTerms(in: action).map(normalized)
            return combine(terms, with: ActionExpr.and) ?? action
        case .or:
            let terms = disjunctionTerms(in: action).map(normalized)
            return combine(terms, with: ActionExpr.or) ?? action
        case .existsAction(let binder, let set, let body):
            return .existsAction(binder, set, normalized(body))
        case .define(let binder, let value, let body):
            return .define(binder, value, normalized(body))
        case .ifElse(let condition, let then, let otherwise):
            return .ifElse(condition, normalized(then), normalized(otherwise))
        case .authoredTurn, .assign, .unchanged, .guard_, .authoredGuard, .queueCapacityGuard:
            return action
        }
    }

    private static func conjunctionTerms(in action: ActionExpr) -> [ActionExpr] {
        var pending = [action]
        var terms: [ActionExpr] = []
        while let next = pending.popLast() {
            if case .and(let left, let right) = next {
                pending.append(right)
                pending.append(left)
            } else {
                terms.append(next)
            }
        }
        return terms
    }

    private static func disjunctionTerms(in action: ActionExpr) -> [ActionExpr] {
        var pending = [action]
        var terms: [ActionExpr] = []
        while let next = pending.popLast() {
            if case .or(let left, let right) = next {
                pending.append(right)
                pending.append(left)
            } else {
                terms.append(next)
            }
        }
        return terms
    }

    private static func combine(
        _ actions: [ActionExpr],
        with operation: (ActionExpr, ActionExpr) -> ActionExpr
    ) -> ActionExpr? {
        var level = actions
        while level.count > 1 {
            var next: [ActionExpr] = []
            next.reserveCapacity((level.count + 1) / 2)
            var index = 0
            while index < level.count {
                if level.indices.contains(index + 1) {
                    next.append(operation(level[index], level[index + 1]))
                } else {
                    next.append(level[index])
                }
                index += 2
            }
            level = next
        }
        return level.first
    }
}
