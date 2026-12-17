extension IRAction {
    func traverse(
        scope: IRStructuralScope, mode: IRStructuralMode,
        observe: IRStructuralObserver, expression: IRStructuralExpression
    ) rethrows -> Self {
        // Swift 6.4 miscompiles the rethrow path when the switch is inlined in this closure.
        try IRStructuralChildren<Self>.walk([self], scope: scope, mode: mode) {
            try $0.structuralChildren(scope: $1, observe: observe, expression: expression)
        }[0]
    }

    private func structuralChildren(
        scope: IRStructuralScope, observe: IRStructuralObserver, expression: IRStructuralExpression
    ) rethrows -> IRStructuralChildren<Self> {
        switch self {
        case .assign(let target, let value):
            try observe(.actionDestination(target), scope)
            let updated = try expression(value, scope, .assignmentValue(target))
            return .leaf { .assign(target, updated) }
        case .unchanged(let target):
            try observe(.actionDestination(target), scope)
            return .leaf { self }
        case .guard_(let predicate):
            let updated = try expression(predicate, scope, .condition)
            return .leaf { .guard_(updated.recordingGuard(predicate.guardObservation)) }
        case .existsAction(let binder, let domain, let body):
            try observe(.actionBinder(binder), scope)
            let updated = try expression(domain, scope, .domain)
            return .branch([body], scope.binding(binder)) { .existsAction(binder, updated, $0[0]) }
        case .define(let definition, let value, let body):
            let binder = definition.binder
            try observe(.actionBinder(binder), scope)
            if let target = definition.target { try observe(.actionDestination(target), scope) }
            let updated = try expression(value, scope, .value)
            return .branch([body], scope.binding(binder)) { .define(definition, updated, $0[0]) }
        case .ifElse(let condition, let yes, let no):
            let updated = try expression(condition, scope, .condition)
            return .branch([yes, no], scope) { .ifElse(updated, $0[0], $0[1]) }
        case .and(let left, let right):
            return .branch([left, right], scope) { .and($0[0], $0[1]) }
        case .or(let left, let right):
            return .branch([left, right], scope) { .or($0[0], $0[1]) }
        }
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
