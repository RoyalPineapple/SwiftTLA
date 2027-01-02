import SwiftTLACheckedModel
import SwiftTLAFormalStrings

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
    /// A value the export names because the step reads it more than once. TLC evaluates a `LET` again at each read
    /// while it computes a step, so it is written `\E name \in {value}`, which TLC evaluates once.
    case once(TLAName, TLA, Transition)
    /// The end of a path: the new value of each field that was assigned, by field position.
    case update([Int: TLA])
    /// The end of a path that runs Swift the export cannot translate: every field takes a value the check saw the
    /// action give, looked up by the state and arguments before the action (`UntranslatedResults`).
    case results(action: String, key: TLA)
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

    /// Sequence straight-line statements and joined branches without retaining a
    /// Swift call frame per binding. Only separate alternatives need their own walk.
    private func step(_ body: [Stmt], _ initial: Translator.Scope, path start: Path) throws(ExportDefect) -> Step {
        var current = initial
        var history = start
        var pending: [(Step) -> Step] = []
        func finish(_ result: Step) -> Step {
            pending.reversed().reduce(result) { step, wrap in wrap(step) }
        }
        var rest = body[...]
        while let first = rest.popFirst() {
            let path = history
            let scope = current
            func here(_ condition: TLA?, target: Int? = nil) -> TLA? {
                guard translate.reportingFailures, let failure = condition?.failure else { return condition }
                return condition?.reporting(failure.after(
                    path.writes, target: target, action: path.action, branch: path.branch, choices: path.choices))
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
                    return finish(Step(transition: .guarded(.bool(false), .update(scope.assigned)), defined: nil,
                        assertions: Dictionary(uniqueKeysWithValues: sites.map { ($0, .bool(true)) })))
                }
                let test = try translate.expression(condition, scope)
                pending.append { after in
                    // What follows a `#when` runs only if it let the step through.
                    Step(
                        transition: path.guarded(test.defined, .guarded(test.tla, after.transition)),
                        defined: Defined.all([here(test.defined), Defined.when(test.tla, after.defined)]),
                        assertions: after.assertions.mapValues { reached(test.defined, reached(test.tla, $0)) })
                }
            case .assertion(let condition, let site):
                let test = try translate.expression(condition, scope)
                pending.append { after in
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
                }
            case .assign(let field, let value, _):
                var next = scope
                let assigned = try translate.expression(value, scope)
                // A comparison names every write. Otherwise a write is named only when the field is written again later,
                // so the later write would copy it, and its value is more than a name or a literal.
                func writtenAgain(_ statements: ArraySlice<Stmt>) -> Bool {
                    statements.contains { statement in
                        switch statement {
                        case .assign(let other, _, _): other.index == field.index
                        case .branch(_, let yes, let no, _): writtenAgain(yes[...]) || writtenAgain(no[...])
                        default: false
                        }
                    }
                }
                let token = assigned.tla.text.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "\"" }
                    || ["<<>>", "{}"].contains(assigned.tla.text)
                let named = path.bindWrites && (self.translate.reportingFailures || (!token && writtenAgain(rest)))
                let name = named ? translate.fresh("__write") : nil
                let saved = name.map(TLA.name) ?? assigned.tla
                next.assigned[field.index] = saved
                var prefix = path
                if self.translate.reportingFailures { prefix.writes.append((target: field.index, value: saved)) }
                current = next
                history = prefix
                pending.append { after in
                    if let name {
                        let bound: Transition = translate.reportingFailures
                            ? .bind(name, assigned.tla, after.transition) : .once(name, assigned.tla, after.transition)
                        return Step(transition: path.guarded(assigned.defined, bound),
                            defined: Defined.all([here(assigned.defined, target: field.index), Defined.binding(name, assigned.tla, after.defined)]),
                            assertions: after.assertions.mapValues { reached(assigned.defined, .letIn(name, assigned.tla, $0)) })
                    }
                    return Step(transition: path.guarded(assigned.defined, after.transition),
                        defined: Defined.all([here(assigned.defined, target: field.index), after.defined]),
                        assertions: after.assertions.mapValues { reached(assigned.defined, $0) })
                }
            case .pick(let local, let values, _), .request(let local?, let values?, _):
                let domain = try translate.members(values, scope)
                let name = translate.names.locals[local.index]
                var picked = path
                if path.checksEachChoice { picked.choices.append(.name(name)) }
                history = picked
                pending.append { after in
                    // Existence gives the transitions. Safety must hold for every choice, even
                    // when a different member can complete the step without a trap.
                    Step(transition: path.guarded(domain.defined, .pick(name, domain.tla, after.transition)),
                        defined: Defined.all([here(domain.defined), Defined.choices(name, in: domain.tla, after.defined)]),
                        assertions: after.assertions.mapValues { reached(domain.defined, .quantified(.forAll, name, in: domain.tla, $0)) })
                }
            case .request:
                // A request without a reply has no visible state change.
                continue
            case .untranslated:
                // The rest of the action is the author's compiled Swift. Its guards above stay translated.
                // The action's TLA+ name, as the check's formal call names it.
                let action = translate.names.actions[path.action].text
                let key = UntranslatedResults.fieldOrder(translate.names.fields).map { translate.current($0) } + initial.parameters
                return finish(Step(transition: .results(action: action, key: .tuple(key)), defined: nil))
            case .local(let local, let value, _):
                // The `let` is written as a `LET`, not copied into each use: a copy placed under a
                // binder that reuses one of its bound names would change meaning.
                let bound = try translate.expression(value, scope)
                let name = translate.names.locals[local.index]
                pending.append { after in
                    Step(
                        transition: path.guarded(bound.defined, .bind(name, bound.tla, after.transition)),
                        defined: Defined.all([here(bound.defined), Defined.binding(name, bound.tla, after.defined)]),
                        assertions: after.assertions.mapValues { reached(bound.defined, .letIn(name, bound.tla, $0)) })
                }
            case .branch(let condition, let yes, let no, _):
                if let joined = try join(condition, yes, no, rest, scope, path: path) {
                    current = joined.scope
                    pending.append(joined.wrap)
                    continue
                }
                // What follows the `if` runs after either arm, so it continues both.
                let test = try translate.expression(condition, scope)
                var lhs = path, rhs = path
                if self.translate.reportingFailures { lhs.branch.append(0); rhs.branch.append(1) }
                let taken = try step(yes + rest, scope, path: lhs)
                let other = try step(no + rest, scope, path: rhs)
                var assertions: [SourceSpan: TLA] = [:]
                for site in Set(taken.assertions.keys).union(other.assertions.keys) {
                    let check = Defined.either(test.tla, taken.assertions[site], other.assertions[site])
                    assertions[site] = check.map { reached(test.defined, $0) }
                }
                return finish(Step(
                    transition: path.guarded(test.defined, .branch(test.tla, taken.transition, other.transition)),
                    defined: Defined.all([here(test.defined), Defined.either(test.tla, taken.defined, other.defined)]), assertions: assertions))
            }
        }
        return finish(Step(transition: .update(current.assigned), defined: nil))
    }
}

extension Sequencer {
    /// What follows an `if` is written once, not once in each arm. The arms become one value, named once: the record
    /// of every field either arm changes, as each path through the arms leaves it, and whether the path let the step
    /// through. What follows reads those fields from the record. Copying what follows into both arms instead doubles
    /// the text at every `if` that another `if` follows.
    ///
    /// `nil` keeps the copies: when nothing that follows branches again (two copies at most), when an arm picks (a
    /// picked value is bound only inside its arm), and in a comparison, whose failure reports name the branch path of
    /// every site.
    private func join(
        _ condition: Expr, _ yes: [Stmt], _ no: [Stmt], _ rest: ArraySlice<Stmt>, _ scope: Translator.Scope, path: Path
    ) throws(ExportDefect) -> (scope: Translator.Scope, wrap: (Step) -> Step)? {
        guard !translate.reportingFailures, rest.contains(where: \.branches),
            !(yes + no).contains(where: \.picks) else { return nil }
        // Swift scopes a `let` in an arm to the arm. Keep the copies if what follows still reads one.
        let armLocals = Set((yes + no).flatMap(\.boundLocals))
        guard !rest.flatMap(\.expressions).contains(where: { $0.reads(armLocals) }) else { return nil }
        let test = try translate.expression(condition, scope)
        let taken = try step(yes, scope, path: path)
        let other = try step(no, scope, path: path)
        // Every field some path leaves with a value other than the one it had before the `if`.
        func changed(_ transition: Transition, into fields: inout Set<Int>, refuses: inout Bool) {
            switch transition {
            case .guarded(_, let rest), .checked(_, let rest):
                refuses = true
                changed(rest, into: &fields, refuses: &refuses)
            case .pick(_, _, let rest), .bind(_, _, let rest), .once(_, _, let rest): changed(rest, into: &fields, refuses: &refuses)
            case .branch(_, let lhs, let rhs):
                changed(lhs, into: &fields, refuses: &refuses)
                changed(rhs, into: &fields, refuses: &refuses)
            case .update(let assigned):
                for (field, value) in assigned where scope.assigned[field]?.text != value.text { fields.insert(field) }
            case .results: fields.formUnion(translate.names.fields.indices)
            }
        }
        var fields: Set<Int> = []
        var refuses = false
        changed(taken.transition, into: &fields, refuses: &refuses)
        changed(other.transition, into: &fields, refuses: &refuses)
        let order = fields.sorted()
        let labels = order.map { translate.names.fields[$0] }
        var allowedLabel = TLAName(known: "allowed")
        var suffix = 1
        while labels.contains(allowedLabel) {
            suffix += 1
            allowedLabel = TLAName(known: "allowed\(suffix)")
        }
        func before(_ field: Int) -> TLA { scope.assigned[field] ?? translate.current(field) }
        func outcome(_ allowed: Bool, _ value: (Int) -> TLA) -> TLA {
            let values = zip(labels, order).map { ($0, value($1)) }
            return .record(refuses ? [(allowedLabel, .bool(allowed))] + values : values)
        }
        func value(_ transition: Transition) throws(ExportDefect) -> TLA {
            switch transition {
            case .guarded(let condition, let rest), .checked(let condition, let rest):
                return .ifThenElse(condition, try value(rest), outcome(false, before))
            case .pick: throw ExportDefect("An arm with a pick reached the join of an if.")
            case .bind(let name, let bound, let rest), .once(let name, let bound, let rest): return .letIn(name, bound, try value(rest))
            case .branch(let condition, let lhs, let rhs): return .ifThenElse(condition, try value(lhs), try value(rhs))
            case .update(let assigned): return outcome(true) { assigned[$0] ?? before($0) }
            case .results: throw ExportDefect("Untranslated Swift reached the join of an if.")
            }
        }
        let joined = try TLA.ifThenElse(test.tla, value(taken.transition), value(other.transition))
        let name = translate.fresh("__join")
        var next = scope
        for (label, field) in zip(labels, order) { next.assigned[field] = .field(.name(name), label) }
        return (next, { after in
            let allowed = TLA.field(.name(name), allowedLabel)
            let continued = refuses ? Transition.guarded(allowed, after.transition) : after.transition
            let restDefined = refuses ? Defined.when(allowed, after.defined) : after.defined
            let armsDefined = Defined.either(test.tla, taken.defined, other.defined)
            var assertions: [SourceSpan: TLA] = [:]
            for site in Set(taken.assertions.keys).union(other.assertions.keys) {
                assertions[site] = Defined.either(test.tla, taken.assertions[site], other.assertions[site])
            }
            for (site, check) in after.assertions {
                let reached = refuses ? TLA.infix(.implies, allowed, check) : check
                let bound = TLA.letIn(name, joined, reached)
                assertions[site] = armsDefined.map { .infix(.implies, $0, bound) } ?? bound
            }
            if let guardDefined = test.defined { assertions = assertions.mapValues { .infix(.implies, guardDefined, $0) } }
            return Step(transition: .once(name, joined, continued),
                defined: Defined.all([test.defined, armsDefined, Defined.binding(name, joined, restDefined)]),
                assertions: assertions)
        })
    }
}

private extension Stmt {
    var branches: Bool {
        if case .branch = self { return true }
        return false
    }

    var picks: Bool {
        switch self {
        case .pick, .request(_?, _?, _): true
        case .branch(_, let yes, let no, _): yes.contains(where: \.picks) || no.contains(where: \.picks)
        default: false
        }
    }

    var boundLocals: [LocalID] {
        switch self {
        case .local(let local, _, _), .pick(let local, _, _), .request(let local?, _, _): [local]
        case .branch(_, let yes, let no, _): (yes + no).flatMap(\.boundLocals)
        default: []
        }
    }
}

private extension Expr {
    func reads(_ locals: Set<LocalID>) -> Bool {
        guard !locals.isEmpty else { return false }
        if case .local(let id) = kind, locals.contains(id) { return true }
        return children.contains { $0.reads(locals) }
    }
}
