package enum ActionTarget: Hashable, Sendable {
    case named(String)
    case programCounter
    case procedureStack
}

package enum ActionDefinition: Hashable, Sendable {
    case local(String)
    case write(String, target: String)

    package var name: String {
        switch self {
        case .local(let name), .write(let name, _): name
        }
    }

    package var writeTarget: String? {
        guard case .write(_, let target) = self else { return nil }
        return target
    }

    package func renamingBinder(to name: String) -> Self {
        switch self {
        case .local: .local(name)
        case .write(_, let target): .write(name, target: target)
        }
    }
}

/// The native operation belongs to the authored input or to one specific
/// process continuation. In either case its method publishes the complete step.
package struct AuthoredTurn: Hashable, Sendable {
    package enum Position: Hashable, Sendable {
        case input
        case process(Int, turn: Int)
    }
    package let position: Position
    package let method: String
    package let identity: String

    package init(position: Position, method: String, identity: String) {
        self.position = position
        self.method = method
        self.identity = identity
    }
}

package indirect enum ActionExpr: Hashable, Sendable {
    case authoredTurn(AuthoredTurn)
    case assign(ActionTarget, StateExpr)
    case unchanged(ActionTarget)
    case guard_(StateExpr)
    case authoredGuard(StateExpr, armOffset: Int)
    /// Guard inserted by paired-machine lowering when a step appends to an outbox.
    @_documentation(visibility: internal)
    case queueCapacityGuard(StateExpr)
    case existsAction(String, StateExpr, ActionExpr)
    case ifElse(StateExpr, ActionExpr, ActionExpr)
    case define(ActionDefinition, StateExpr, ActionExpr)
    case and(ActionExpr, ActionExpr)
    case or(ActionExpr, ActionExpr)

}

extension NamedAction {
    package func completingFrame(
        variables: [NamedVar], preservingOuterDomain: Bool = true
    ) -> NamedAction {
        func complete(_ action: ActionExpr) -> ActionExpr {
            ActionNormalization.complete(action, variables: variables)
        }
        let completed: ActionExpr
        if preservingOuterDomain, case .existsAction(let binder, let domain, let member) = body {
            completed = .existsAction(binder, domain, complete(member))
        } else {
            completed = complete(body)
        }
        return NamedAction(name: name, body: completed, bindings: bindings, isTermination: isTermination)
    }

    package func substitutingVariables(_ replacements: [String: StateExpr]) -> NamedAction {
        guard sourceIssue == nil, !replacements.isEmpty else { return self }
        let scoped = bindings.reversed().reduce(body) { body, binding in
            .existsAction(binding.name, binding.domain, body)
        }
        var substituted = scoped.substitutingVariables(replacements)
        let bindings = bindings.map { binding -> ActionBinding in
            guard case .existsAction(let name, let domain, let body) = substituted else {
                preconditionFailure("Substitution must preserve action binding scopes")
            }
            substituted = body
            return ActionBinding(name: name, domain: domain, generatedSwiftType: binding.generatedSwiftType)
        }
        return NamedAction(name: name, body: substituted, bindings: bindings, isTermination: isTermination)
    }
}

extension ActionExpr {
    /// Reads and writes the variable `name` wherever this action reads or writes the program counter. A model with
    /// several processes gives each its own counter.
    package func namingProgramCounter(_ name: String) -> ActionExpr {
        func state(_ expression: StateExpr) -> StateExpr { StateExpr.namingProgramCounter(name, in: expression) }
        func target(_ target: ActionTarget) -> ActionTarget { target == .programCounter ? .named(name) : target }
        switch self {
        case .authoredTurn: return self
        case .assign(let written, let value): return .assign(target(written), state(value))
        case .unchanged(let kept): return .unchanged(target(kept))
        case .guard_(let condition): return .guard_(state(condition))
        case .authoredGuard(let condition, let offset): return .authoredGuard(state(condition), armOffset: offset)
        case .queueCapacityGuard(let condition): return .queueCapacityGuard(state(condition))
        case .existsAction(let binder, let values, let body):
            return .existsAction(binder, state(values), body.namingProgramCounter(name))
        case .define(let definition, let value, let body): return .define(definition, state(value), body.namingProgramCounter(name))
        case .ifElse(let condition, let then, let otherwise):
            return .ifElse(state(condition), then.namingProgramCounter(name), otherwise.namingProgramCounter(name))
        case .and(let lhs, let rhs): return .and(lhs.namingProgramCounter(name), rhs.namingProgramCounter(name))
        case .or(let lhs, let rhs): return .or(lhs.namingProgramCounter(name), rhs.namingProgramCounter(name))
        }
    }
}

extension ActionExpr {
    package var isDisabledGuard: Bool {
        switch self {
        case .guard_(.value(.bool(false))), .authoredGuard(.value(.bool(false)), _), .queueCapacityGuard(.value(.bool(false))): true
        default: false
        }
    }

    package func substitutingVariable(_ name: String, with replacement: StateExpr) -> ActionExpr {
        substitutingVariables([name: replacement])
    }

    package func substitutingVariables(_ replacements: [String: StateExpr]) -> ActionExpr {
        guard !replacements.isEmpty else { return self }
        func state(_ expression: StateExpr) -> StateExpr {
            StateExpr.substituteVariables(replacements, in: expression)
        }
        func action(_ expression: ActionExpr) -> ActionExpr {
            expression.substitutingVariables(replacements)
        }
        func scope(_ binder: String, _ body: ActionExpr) -> (String, ActionExpr) {
            let scoped = replacements.filter { $0.key != binder }
            guard !scoped.isEmpty else { return (binder, body) }
            let freeVariables = Set(scoped.values.flatMap(\.freeVariableNames))
            guard freeVariables.contains(binder) else {
                return (binder, body.substitutingVariables(scoped))
            }
            let fresh = StateExpr.freshBoundName(binder, avoiding: body.scopeNames
                .union(freeVariables).union(scoped.keys).union([binder]))
            let renamed = body.substitutingVariable(binder, with: .variable(fresh))
            return (fresh, renamed.substitutingVariables(scoped))
        }
        switch self {
        case .assign(let target, let value): return .assign(target, state(value))
        case .authoredTurn, .unchanged: return self
        case .guard_(let condition): return .guard_(state(condition))
        case .authoredGuard(let condition, let offset): return .authoredGuard(state(condition), armOffset: offset)
        case .queueCapacityGuard(let condition): return .queueCapacityGuard(state(condition))
        case .existsAction(let binder, let values, let body):
            let (name, body) = scope(binder, body)
            return .existsAction(name, state(values), body)
        case .define(let definition, let value, let body):
            let (name, body) = scope(definition.name, body)
            return .define(definition.renamingBinder(to: name), state(value), body)
        case .ifElse(let condition, let then, let otherwise): return .ifElse(state(condition), action(then), action(otherwise))
        case .and(let lhs, let rhs): return .and(action(lhs), action(rhs))
        case .or(let lhs, let rhs): return .or(action(lhs), action(rhs))
        }
    }

    package var scopeNames: Set<String> { frameScope.names }

    var frameScope: (names: Set<String>, containsTurn: Bool) {
        var containsTurn = false
        var pending = [self]
        var names: Set<String> = []
        while let action = pending.popLast() {
            switch action {
            case .authoredTurn: containsTurn = true
            case .assign(let target, let value):
                if case .named(let name) = target { names.insert(name) }
                names.formUnion(value.freeVariableNames)
            case .unchanged(let target):
                if case .named(let name) = target { names.insert(name) }
            case .guard_(let condition), .authoredGuard(let condition, _), .queueCapacityGuard(let condition):
                names.formUnion(condition.freeVariableNames)
            case .existsAction(let binder, let value, let body):
                names.formUnion(value.freeVariableNames)
                names.insert(binder)
                pending.append(body)
            case .define(let definition, let value, let body):
                names.formUnion(value.freeVariableNames)
                names.insert(definition.name)
                if let target = definition.writeTarget { names.insert(target) }
                pending.append(body)
            case .ifElse(let condition, let then, let otherwise):
                names.formUnion(condition.freeVariableNames)
                pending.append(contentsOf: [then, otherwise])
            case .and(let lhs, let rhs), .or(let lhs, let rhs): pending.append(contentsOf: [lhs, rhs])
            }
        }
        return (names, containsTurn)
    }
}

extension ActionExpr {
    @discardableResult package static func && (lhs: ActionExpr, rhs: ActionExpr) -> ActionExpr { .and(lhs, rhs) }
    @discardableResult package static func || (lhs: ActionExpr, rhs: ActionExpr) -> ActionExpr { .or(lhs, rhs) }
}

extension ActionExpr {
    @discardableResult package static func && (lhs: ActionExpr, rhs: StateExpr) -> ActionExpr { .and(lhs, .guard_(rhs)) }
    @discardableResult package static func && (lhs: StateExpr, rhs: ActionExpr) -> ActionExpr { .and(.guard_(lhs), rhs) }
    @discardableResult package static func || (lhs: ActionExpr, rhs: StateExpr) -> ActionExpr { .or(lhs, .guard_(rhs)) }
    @discardableResult package static func || (lhs: StateExpr, rhs: ActionExpr) -> ActionExpr { .or(.guard_(lhs), rhs) }
}

extension ActionExpr {
    @discardableResult
    package static func && (lhs: some TypedExpression<Bool>, rhs: ActionExpr) -> ActionExpr {
        .and(.guard_(lhs.stateExpr), rhs)
    }

    @discardableResult
    package static func && (lhs: ActionExpr, rhs: some TypedExpression<Bool>) -> ActionExpr {
        .and(lhs, .guard_(rhs.stateExpr))
    }

    @discardableResult
    package static func || (lhs: some TypedExpression<Bool>, rhs: ActionExpr) -> ActionExpr {
        .or(.guard_(lhs.stateExpr), rhs)
    }

    @discardableResult
    package static func || (lhs: ActionExpr, rhs: some TypedExpression<Bool>) -> ActionExpr {
        .or(lhs, .guard_(rhs.stateExpr))
    }
}

package func renameVar(_ from: String, to: String, in action: ActionExpr) -> ActionExpr {
    func r(_ s: StateExpr) -> StateExpr { renameVar(from, to: to, in: s) }
    func ra(_ a: ActionExpr) -> ActionExpr { renameVar(from, to: to, in: a) }
    switch action {
    case .authoredTurn: return action
    case .assign(let target, let e): return .assign(rename(target), r(e))
    case .unchanged(let target): return .unchanged(rename(target))
    case .guard_(let e): return .guard_(r(e))
    case .authoredGuard(let e, let offset): return .authoredGuard(r(e), armOffset: offset)
    case .queueCapacityGuard(let e): return .queueCapacityGuard(r(e))
    case .existsAction(let v, let s, let b):
        return .existsAction(v, r(s), v == from ? b : ra(b))
    case .ifElse(let c, let t, let e): return .ifElse(r(c), ra(t), ra(e))
    case .define(let definition, let expr, let body):
        let renamed = definition.writeTarget == from ? ActionDefinition.write(definition.name, target: to) : definition
        return .define(renamed, r(expr), definition.name == from ? body : ra(body))
    case .and(let a, let b): return .and(ra(a), ra(b))
    case .or(let a, let b): return .or(ra(a), ra(b))
    }

    func rename(_ target: ActionTarget) -> ActionTarget {
        guard case .named(let name) = target, name == from else { return target }
        return .named(to)
    }
}
