import SwiftTLACheckedModel

extension Translator {
    struct Temporal {
        let formula: TLA
        let statesDefined: TLA?
        let stepsDefined: TLA?
    }

    /// The author's Swift property constructs both branches of a conditional, then the
    /// initial state chooses the obligation. A step closure alone skips its predicate
    /// when the selected value does not change.
    func temporal(_ shape: Model.Temporal.Shape, _ scope: Scope, variables: TLAName) throws(ExportDefect) -> Temporal {
        switch shape {
        case .all(let children):
            var terms: [Temporal] = []
            for child in children { terms.append(try temporal(child, scope, variables: variables)) }
            return Temporal(formula: .conjunction(terms.map(\.formula)),
                statesDefined: Defined.all(terms.map(\.statesDefined)), stepsDefined: Defined.all(terms.map(\.stepsDefined)))
        case .conditional(let condition, let yes, let no):
            let test = try expression(condition, scope)
            let first = try temporal(yes, scope, variables: variables)
            let second = try temporal(no, scope, variables: variables)
            // TLC accepts a boxed action at the property boundary, but not inside
            // a temporal IF. Only its initial choice can be simplified here.
            let selected: Bool?
            switch (yes, no) {
            case (.alwaysStep, _), (_, .alwaysStep): selected = initialTruth(condition)
            default: selected = nil
            }
            let formula = selected.map { $0 ? first.formula : second.formula }
                ?? .ifThenElse(test.tla, first.formula, second.formula)
            return Temporal(formula: formula,
                statesDefined: Defined.all([test.defined, first.statesDefined, second.statesDefined]),
                stepsDefined: Defined.all([first.stepsDefined, second.stepsDefined]))
        case .alwaysStep(let selected, let before, let after, let predicate):
            let value = try expression(selected, scope)
            var comparing = scope
            let next = TLA.prime(value.tla)
            comparing.locals[before.index] = value.tla
            comparing.locals[after.index] = next
            let test = try expression(predicate, comparing)
            let unchanged = TLA.infix(.equal, value.tla, next)
            let action = TLA.ifThenElse(unchanged, .bool(true), test.tla)
            return Temporal(formula: .prefix(.always, .stepOrStutter(action, variables)),
                statesDefined: value.defined, stepsDefined: Defined.unless(unchanged, test.defined))
        case .leadsTo(let from, let to):
            let source = try expression(from, scope)
            let target = try expression(to, scope)
            return Temporal(formula: .infix(.leadsTo, source.tla, target.tla),
                statesDefined: Defined.all([source.defined, target.defined]), stepsDefined: nil)
        case .eventuallyIfEver(let trigger, let target):
            let first = try expression(trigger, scope)
            let second = try expression(target, scope)
            return Temporal(formula: .infix(.implies, .prefix(.eventually, first.tla), .prefix(.eventually, second.tla)),
                statesDefined: Defined.all([first.defined, second.defined]), stepsDefined: nil)
        case .always(let predicate): return try stateProperty(predicate, scope) { .prefix(.always, $0) }
        case .eventually(let predicate): return try stateProperty(predicate, scope) { .prefix(.eventually, $0) }
        case .alwaysEventually(let predicate): return try stateProperty(predicate, scope) { .prefix(.always, .prefix(.eventually, $0)) }
        case .eventuallyAlways(let predicate): return try stateProperty(predicate, scope) { .prefix(.eventually, .prefix(.always, $0)) }
        }
    }

    /// Only substitute direct field starts. A preferred value for an initial
    /// choice gives no information about the other allowed starts.
    private func initialTruth(_ test: Expr) -> Bool? {
        func start(_ expression: Expr) -> Expr {
            guard case .field(let id) = expression.kind,
                  case .value(let value) = model.fields[id.index].start else { return expression }
            return value
        }
        switch test.kind {
        case .apply(.not, let args):
            guard case .bool(let value) = start(args[0]).kind else { return nil }
            return !value
        case .apply(let op, let args) where op == .equal || op == .notEqual:
            guard let left = start(args[0]).writtenNumber, let right = start(args[1]).writtenNumber else { return nil }
            return op == .equal ? left == right : left != right
        default:
            guard case .bool(let value) = start(test).kind else { return nil }
            return value
        }
    }

    private func stateProperty(_ predicate: Expr, _ scope: Scope, _ formula: (TLA) -> TLA) throws(ExportDefect) -> Temporal {
        let test = try expression(predicate, scope)
        return Temporal(formula: formula(test.tla), statesDefined: test.defined, stepsDefined: nil)
    }
}
