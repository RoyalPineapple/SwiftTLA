import SwiftTLACheckedModel

/// An action body as one step: guards, then the value every changed field takes.
///
/// A body is statements that run in order; a TLA+ action is one formula over the state before
/// the step. This file is the only code that knows the difference. It walks the body once,
/// carrying what each field and `let` holds so far as an expression over the state before the
/// step, so `x = x + 1; y = x` becomes `x' = x + 1` and `y' = x + 1`.
indirect enum Transition {
    case guarded(TLA, Transition)
    case branch(TLA, Transition, Transition)
    /// The end of a path: the new value of each field that was assigned, by field position.
    case update([Int: TLA])
}

struct Sequencer {
    let translate: Translator

    func transition(_ body: [Stmt], _ scope: Translator.Scope) throws(ExportDefect) -> Transition {
        guard let first = body.first else { return .update(scope.assigned) }
        let rest = Array(body.dropFirst())
        switch first {
        case .when(let condition, _):
            return .guarded(try translate.expression(condition, scope), try transition(rest, scope))
        case .assign(let field, let value, _):
            var next = scope
            next.assigned[field.index] = try translate.expression(value, scope)
            return try transition(rest, next)
        case .local(let local, let value, _):
            var next = scope
            next.locals[local.index] = try translate.expression(value, scope)
            return try transition(rest, next)
        case .branch(let condition, let yes, let no, _):
            // What follows the `if` runs after either arm, so it continues both.
            return .branch(
                try translate.expression(condition, scope), try transition(yes + rest, scope), try transition(no + rest, scope))
        }
    }
}
