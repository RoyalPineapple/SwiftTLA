import SwiftTLACheckedModel

/// An action body as one step: guards, then the value every changed field takes.
///
/// A body is statements that run in order; a TLA+ action is one formula over the state before
/// the step. This file is the only code that knows the difference. It walks the body once,
/// carrying what each field and `let` holds so far as an expression over the state before the
/// step, so `x = x + 1; y = x` becomes `x' = x + 1` and `y' = x + 1`.
indirect enum Transition {
    case guarded(TLA, Transition)
    case pick(TLAName, TLA, Transition)
    case branch(TLA, Transition, Transition)
    /// A `let`: the name holds the value in everything that follows.
    case bind(TLAName, TLA, Transition)
    /// The end of a path: the new value of each field that was assigned, by field position.
    case update([Int: TLA])
}

struct Sequencer {
    let translate: Translator

    /// A body as one step, and the condition under which Swift runs it without a trap
    /// (`nil` when it cannot trap).
    struct Step {
        let transition: Transition
        let defined: TLA?
        /// An assertion after a branch can be reached from either arm. Its source
        /// position identifies it through both paths and every preceding binding.
        var assertions: [SourceSpan: TLA] = [:]
    }

    func step(_ body: [Stmt], _ scope: Translator.Scope) throws(ExportDefect) -> Step {
        // Keep physical bindings for repeated assignments and direct copies.
        // Equal values alone cannot identify which write a later read used.
        var fields: Set<Int> = []
        let bindWrites = translate.reportingFailures && body.contains { statement in
            guard case .assign(let field, let value, _) = statement else { return false }
            if case .field(let source) = value.kind, fields.contains(source.index) { return true }
            return !fields.insert(field.index).inserted
        }
        return try step(body, scope, writes: [], branch: [], bindWrites: bindWrites)
    }

    private func step(
        _ body: [Stmt], _ scope: Translator.Scope, writes: [(target: Int, value: TLA)], branch: [Int], bindWrites: Bool
    ) throws(ExportDefect) -> Step {
        guard let first = body.first else { return Step(transition: .update(scope.assigned), defined: nil) }
        let rest = Array(body.dropFirst())
        func here(_ condition: TLA?, target: Int? = nil) -> TLA? {
            guard translate.reportingFailures, let failure = condition?.failure else { return condition }
            return condition?.reporting(failure.after(writes, target: target, branch: branch))
        }
        func reached(_ guardCondition: TLA?, _ value: TLA) -> TLA {
            guard let guardCondition else { return value }
            return .infix(.implies, guardCondition, value)
        }
        switch first {
        case .when(let condition, _):
            if translate.words != nil, case .bool(false) = condition.kind {
                let sites = Set(rest.flatMap(\.assertionSites))
                return Step(transition: .guarded(.bool(false), .update(scope.assigned)), defined: nil,
                    assertions: Dictionary(uniqueKeysWithValues: sites.map { ($0, .bool(true)) }))
            }
            let test = try translate.expression(condition, scope)
            let after = try step(rest, scope, writes: writes, branch: branch, bindWrites: bindWrites)
            // What follows a `#when` runs only if it let the step through.
            return Step(
                transition: .guarded(test.tla, after.transition),
                defined: Defined.all([here(test.defined), Defined.when(test.tla, after.defined)]),
                assertions: after.assertions.mapValues { reached(test.defined, reached(test.tla, $0)) })
        case .assertion(let condition, let site):
            let test = try translate.expression(condition, scope)
            let after = try step(rest, scope, writes: writes, branch: branch, bindWrites: bindWrites)
            // A failed assertion violates the invariant, even when a later guard
            // refuses the step or a different choice can complete it.
            var assertions = after.assertions.mapValues { reached(test.defined, reached(test.tla, $0)) }
            if translate.reportingFailures { assertions[site] = reached(test.defined, test.tla) }
            return Step(transition: after.transition,
                defined: Defined.all([here(test.defined), test.tla, Defined.when(test.tla, after.defined)]), assertions: assertions)
        case .assign(let field, let value, _):
            var next = scope
            let assigned = try translate.expression(value, scope)
            let name = bindWrites ? translate.fresh("__write") : nil
            let saved = name.map(TLA.name) ?? assigned.tla
            next.assigned[field.index] = saved
            let prefix = translate.reportingFailures ? writes + [(target: field.index, value: saved)] : []
            let after = try step(rest, next, writes: prefix, branch: branch, bindWrites: bindWrites)
            if let name {
                return Step(transition: .bind(name, assigned.tla, after.transition),
                    defined: Defined.all([here(assigned.defined, target: field.index), Defined.binding(name, assigned.tla, after.defined)]),
                    assertions: after.assertions.mapValues { reached(assigned.defined, .letIn(name, assigned.tla, $0)) })
            }
            return Step(transition: after.transition, defined: Defined.all([here(assigned.defined, target: field.index), after.defined]),
                assertions: after.assertions.mapValues { reached(assigned.defined, $0) })
        case .pick(let local, let values, _):
            let domain = try translate.members(values, scope)
            let name = translate.names.locals[local.index]
            let after = try step(rest, scope, writes: writes, branch: branch, bindWrites: bindWrites)
            // Existence gives the transitions. Safety must hold for every choice, even
            // when a different member can complete the step without a trap.
            return Step(transition: .pick(name, domain.tla, after.transition),
                defined: Defined.all([here(domain.defined), Defined.forEach(name, in: domain.tla, after.defined)]),
                assertions: after.assertions.mapValues { reached(domain.defined, .quantified(.forAll, name, in: domain.tla, $0)) })
        case .local(let local, let value, _):
            // The `let` is written as a `LET`, not copied into each use: a copy placed under a
            // binder that reuses one of its bound names would change meaning.
            let bound = try translate.expression(value, scope)
            let name = translate.names.locals[local.index]
            let after = try step(rest, scope, writes: writes, branch: branch, bindWrites: bindWrites)
            return Step(
                transition: .bind(name, bound.tla, after.transition),
                defined: Defined.all([here(bound.defined), Defined.binding(name, bound.tla, after.defined)]),
                assertions: after.assertions.mapValues { reached(bound.defined, .letIn(name, bound.tla, $0)) })
        case .branch(let condition, let yes, let no, _):
            // What follows the `if` runs after either arm, so it continues both.
            let test = try translate.expression(condition, scope)
            let taken = try step(yes + rest, scope, writes: writes, branch: branch + [0], bindWrites: bindWrites)
            let other = try step(no + rest, scope, writes: writes, branch: branch + [1], bindWrites: bindWrites)
            var assertions: [SourceSpan: TLA] = [:]
            for site in Set(taken.assertions.keys).union(other.assertions.keys) {
                let check = Defined.either(test.tla, taken.assertions[site], other.assertions[site])
                assertions[site] = check.map { reached(test.defined, $0) }
            }
            return Step(
                transition: .branch(test.tla, taken.transition, other.transition),
                defined: Defined.all([here(test.defined), Defined.either(test.tla, taken.defined, other.defined)]), assertions: assertions)
        }
    }
}
