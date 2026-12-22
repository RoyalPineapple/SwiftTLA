import SwiftTLA

extension IRAction {
    /// The rebuild cases hold a node's own parts until its children are rewritten.
    private enum TraversalWork {
        case visit(IRAction, IRStructuralScope)
        case existsAction(BinderID, IRExpr)
        case define(IRDefinition, IRExpr)
        case ifElse(IRExpr)
        case and
        case or
    }

    func traverse(
        scope: IRStructuralScope, mode: IRStructuralMode,
        observe: IRStructuralObserver, expression: IRStructuralExpression
    ) rethrows -> Self {
        var pending: [TraversalWork] = [.visit(self, scope)]
        var results: [Self] = []
        while let work = pending.popLast() {
            switch work {
            case .visit(let action, let scope):
                let leaf = try action.visit(
                    scope: scope, mode: mode, observe: observe, expression: expression, pending: &pending)
                if mode == .rewrite, let leaf { results.append(leaf) }
            case .existsAction(let binder, let domain):
                results.append(.existsAction(binder, domain, results.removeLast()))
            case .define(let definition, let value):
                results.append(.define(definition, value, results.removeLast()))
            case .ifElse(let condition):
                let no = results.removeLast()
                results.append(.ifElse(condition, results.removeLast(), no))
            case .and:
                let right = results.removeLast()
                results.append(.and(results.removeLast(), right))
            case .or:
                let right = results.removeLast()
                results.append(.or(results.removeLast(), right))
            }
        }
        return mode == .read ? self : results[0]
    }

    /// Visits this node's own parts. Returns the visited leaf, or schedules the children and, for a rewrite, the rebuild.
    private func visit(
        scope: IRStructuralScope, mode: IRStructuralMode,
        observe: IRStructuralObserver, expression: IRStructuralExpression,
        pending: inout [TraversalWork]
    ) rethrows -> Self? {
        switch self {
        case .authoredTurn: return self
        case .assign(let target, let value):
            try observe(.actionDestination(target), scope)
            return .assign(target, try expression(value, scope, .assignmentValue(target)))
        case .unchanged(let target):
            try observe(.actionDestination(target), scope)
            return self
        case .guard_(let predicate):
            return .guard_(try expression(predicate, scope, .condition).recordingGuard(predicate.guardObservation))
        case .existsAction(let binder, let domain, let body):
            try observe(.actionBinder(binder), scope)
            let updated = try expression(domain, scope, .domain)
            if mode == .rewrite { pending.append(.existsAction(binder, updated)) }
            pending.append(.visit(body, scope.binding(binder)))
        case .define(let definition, let value, let body):
            try observe(.actionBinder(definition.binder), scope)
            if let target = definition.target { try observe(.actionDestination(target), scope) }
            let updated = try expression(value, scope, .value)
            if mode == .rewrite { pending.append(.define(definition, updated)) }
            pending.append(.visit(body, scope.binding(definition.binder)))
        case .ifElse(let condition, let yes, let no):
            let updated = try expression(condition, scope, .condition)
            if mode == .rewrite { pending.append(.ifElse(updated)) }
            pending.append(.visit(no, scope))
            pending.append(.visit(yes, scope))
        case .and(let left, let right):
            if mode == .rewrite { pending.append(.and) }
            pending.append(.visit(right, scope))
            pending.append(.visit(left, scope))
        case .or(let left, let right):
            if mode == .rewrite { pending.append(.or) }
            pending.append(.visit(right, scope))
            pending.append(.visit(left, scope))
        }
        return nil
    }
}

extension CompiledAction {
    func traverse(
        mode: IRStructuralMode, observe: IRStructuralObserver,
        expression: IRStructuralExpression
    ) rethrows -> (bindings: [CompiledActionBinding], body: IRAction) {
        var scope = IRStructuralScope(.action(id))
        try observe(.action(self), scope)
        let bindings = try mode.map(bindings) { binding in
            let domain = try expression(binding.domain, scope, .domain)
            scope = scope.binding(binding.binder)
            return mode.assemble(binding) {
                .init(binder: binding.binder, sourceName: binding.sourceName,
                    domain: domain, generatedSwiftType: binding.generatedSwiftType)
            }
        }
        let body = try body.traverse(scope: scope, mode: mode, observe: observe, expression: expression)
        return (bindings, body)
    }
}
