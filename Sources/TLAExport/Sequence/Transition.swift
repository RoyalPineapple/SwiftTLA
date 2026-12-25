import SwiftTLACheckedModel

/// An action body as one step: guards, then the value every changed field takes.
///
/// A body is statements that run in order; a TLA+ action is one formula over the state before
/// the step. This file is the only code that knows the difference. It walks the body once,
/// carrying what each field and `let` holds so far as an expression over the state before the
/// step, so `x = x + 1; y = x` becomes `x' = x + 1` and `y' = x + 1`.
indirect enum Transition {
    case guarded(TLA, Transition)
    /// In a choice, reject only the alternative that would trap.
    case checked(TLA, Transition)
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
        var checksEachChoice = false
    }

    private struct Path {
        let action: Int
        let bindWrites: Bool
        let checksEachChoice: Bool
        var writes: [(target: Int, value: TLA)] = []
        var branch: [Int] = []
        var choices: [TLA] = []

        func guarded(_ condition: TLA?, _ transition: Transition) -> Transition {
            guard checksEachChoice, let condition else { return transition }
            return .checked(condition, transition)
        }
    }

    func step(_ body: [Stmt], _ scope: Translator.Scope, action: Int = 0) throws(ExportDefect) -> Step {
        // Keep physical bindings for repeated assignments and direct copies.
        // Equal values alone cannot identify which write a later read used. Outside a comparison
        // a field written twice is named too: copying each write into the next doubles the text
        // at every write, as a member's record does when its action is inlined into its owner's.
        func needsBindings(_ statements: [Stmt], written: inout Set<Int>) -> Bool {
            for statement in statements {
                switch statement {
                case .assign(let field, let value, _):
                    if case .field(let source) = value.kind, written.contains(source.index) { return true }
                    if !written.insert(field.index).inserted { return true }
                case .branch(_, let yes, let no, _):
                    var other = written
                    if needsBindings(yes, written: &written) || needsBindings(no, written: &other) { return true }
                    written.formUnion(other)
                default: continue
                }
            }
            return false
        }
        var fields: Set<Int> = []
        let bindWrites = needsBindings(body, written: &fields)
        func hasChoice(_ statement: Stmt) -> Bool {
            switch statement {
            case .pick, .request(_?, _?, _): true
            case .branch(_, let yes, let no, _): yes.contains(where: hasChoice) || no.contains(where: hasChoice)
            default: false
            }
        }
        let choices = translate.reportingFailures && body.contains(where: hasChoice)
        var result = try step(body, scope, path: Path(action: action, bindWrites: bindWrites, checksEachChoice: choices))
        result.checksEachChoice = choices
        return result
    }

    private func step(_ body: [Stmt], _ scope: Translator.Scope, path: Path) throws(ExportDefect) -> Step {
        guard let first = body.first else { return Step(transition: .update(scope.assigned), defined: nil) }
        let rest = Array(body.dropFirst())
        func here(_ condition: TLA?, target: Int? = nil) -> TLA? {
            guard translate.reportingFailures, let failure = condition?.failure else { return condition }
            return condition?.reporting(failure.after(path.writes, target: target, action: path.action, branch: path.branch, choices: path.choices))
        }
        func reached(_ guardCondition: TLA?, _ value: TLA) -> TLA {
            guard let guardCondition else { return value }
            return .infix(.implies, guardCondition, value)
        }
        switch first {
        case .send: throw ExportDefect("A required linked send reached export without a physical inbox.")
        case .when(let condition, _):
            if translate.words != nil, case .bool(false) = condition.kind {
                let sites = Set(rest.flatMap(\.assertionSites))
                return Step(transition: .guarded(.bool(false), .update(scope.assigned)), defined: nil,
                    assertions: Dictionary(uniqueKeysWithValues: sites.map { ($0, .bool(true)) }))
            }
            let test = try translate.expression(condition, scope)
            let after = try step(rest, scope, path: path)
            // What follows a `#when` runs only if it let the step through.
            return Step(
                transition: path.guarded(test.defined, .guarded(test.tla, after.transition)),
                defined: Defined.all([here(test.defined), Defined.when(test.tla, after.defined)]),
                assertions: after.assertions.mapValues { reached(test.defined, reached(test.tla, $0)) })
        case .assertion(let condition, let site):
            let test = try translate.expression(condition, scope)
            let after = try step(rest, scope, path: path)
            // A failed assertion violates the invariant, even when a later guard
            // refuses the step or a different choice can complete it.
            var assertions = after.assertions.mapValues { reached(test.defined, reached(test.tla, $0)) }
            if translate.reportingFailures { assertions[site] = reached(test.defined, test.tla) }
            // Swift stops at a false assert, so the step never completes past it: the action has no successor
            // there, and the invariant reports it at the state before.
            let stops: Transition = path.checksEachChoice
                ? path.guarded(Defined.all([test.defined, test.tla]), after.transition) : .guarded(test.tla, after.transition)
            return Step(transition: stops,
                defined: Defined.all([here(test.defined), test.tla, Defined.when(test.tla, after.defined)]), assertions: assertions)
        case .assign(let field, let value, _):
            var next = scope
            let assigned = try translate.expression(value, scope)
            // A comparison names every write. Otherwise a write is named only when the field is written again later,
            // so the later write would copy it, and its value is more than a name or a literal.
            func writtenAgain(_ statements: [Stmt]) -> Bool {
                statements.contains { statement in
                    switch statement {
                    case .assign(let other, _, _): other.index == field.index
                    case .branch(_, let yes, let no, _): writtenAgain(yes) || writtenAgain(no)
                    default: false
                    }
                }
            }
            let token = assigned.tla.text.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "\"" }
                || ["<<>>", "{}"].contains(assigned.tla.text)
            let named = path.bindWrites && (translate.reportingFailures || (!token && writtenAgain(rest)))
            let name = named ? translate.fresh("__write") : nil
            let saved = name.map(TLA.name) ?? assigned.tla
            next.assigned[field.index] = saved
            var prefix = path
            if translate.reportingFailures { prefix.writes.append((target: field.index, value: saved)) }
            let after = try step(rest, next, path: prefix)
            if let name {
                return Step(transition: path.guarded(assigned.defined, .bind(name, assigned.tla, after.transition)),
                    defined: Defined.all([here(assigned.defined, target: field.index), Defined.binding(name, assigned.tla, after.defined)]),
                    assertions: after.assertions.mapValues { reached(assigned.defined, .letIn(name, assigned.tla, $0)) })
            }
            return Step(transition: path.guarded(assigned.defined, after.transition),
                defined: Defined.all([here(assigned.defined, target: field.index), after.defined]),
                assertions: after.assertions.mapValues { reached(assigned.defined, $0) })
        case .pick(let local, let values, _):
            let domain = try translate.members(values, scope)
            let name = translate.names.locals[local.index]
            var picked = path
            if path.checksEachChoice { picked.choices.append(.name(name)) }
            let after = try step(rest, scope, path: picked)
            // Existence gives the transitions. Safety must hold for every choice, even
            // when a different member can complete the step without a trap.
            return Step(transition: path.guarded(domain.defined, .pick(name, domain.tla, after.transition)),
                defined: Defined.all([here(domain.defined), Defined.choices(name, in: domain.tla, after.defined)]),
                assertions: after.assertions.mapValues { reached(domain.defined, .quantified(.forAll, name, in: domain.tla, $0)) })
        case .request(let local?, let values?, let at):
            // A request answered in place is a choice of every reply, in the same action.
            return try step([.pick(local, values, at)] + rest, scope, path: path)
        case .request:
            // A request that replies with nothing changes nothing the export sees.
            return try step(rest, scope, path: path)
        case .local(let local, let value, _):
            // The `let` is written as a `LET`, not copied into each use: a copy placed under a
            // binder that reuses one of its bound names would change meaning.
            let bound = try translate.expression(value, scope)
            let name = translate.names.locals[local.index]
            let after = try step(rest, scope, path: path)
            return Step(
                transition: path.guarded(bound.defined, .bind(name, bound.tla, after.transition)),
                defined: Defined.all([here(bound.defined), Defined.binding(name, bound.tla, after.defined)]),
                assertions: after.assertions.mapValues { reached(bound.defined, .letIn(name, bound.tla, $0)) })
        case .branch(let condition, let yes, let no, _):
            // What follows the `if` runs after either arm, so it continues both.
            let test = try translate.expression(condition, scope)
            var lhs = path, rhs = path
            if translate.reportingFailures { lhs.branch.append(0); rhs.branch.append(1) }
            let taken = try step(yes + rest, scope, path: lhs)
            let other = try step(no + rest, scope, path: rhs)
            var assertions: [SourceSpan: TLA] = [:]
            for site in Set(taken.assertions.keys).union(other.assertions.keys) {
                let check = Defined.either(test.tla, taken.assertions[site], other.assertions[site])
                assertions[site] = check.map { reached(test.defined, $0) }
            }
            return Step(
                transition: path.guarded(test.defined, .branch(test.tla, taken.transition, other.transition)),
                defined: Defined.all([here(test.defined), Defined.either(test.tla, taken.defined, other.defined)]), assertions: assertions)
        }
    }
}
