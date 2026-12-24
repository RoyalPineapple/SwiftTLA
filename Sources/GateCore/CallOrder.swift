import SwiftTLACheckedModel

/// What a helper does that matters when calls move: the fields it reads and whether it can stop
/// the program, through the helpers it calls too.
struct HelperFacts {
    let reads: Set<Int>
    let canTrap: Bool
    let asksEnabledness: Bool

    /// The facts of every helper of a model, each closed over the helpers it calls.
    /// A helper the gate refused (`nil`) reads nothing and is taken to trap.
    static func of(_ helpers: [Model.Helper?]) -> [HelperFacts] {
        helpers.indices.map { start in
            var reads: Set<Int> = [], canTrap = false, asksEnabledness = false
            var seen: Set<Int> = [], pending = [start]
            while let next = pending.popLast() {
                guard seen.insert(next).inserted, helpers.indices.contains(next) else { continue }
                guard let value = helpers[next]?.value else {
                    canTrap = true
                    asksEnabledness = true
                    continue
                }
                reads.formUnion(value.readFields)
                asksEnabledness = asksEnabledness || !value.queriedActions.isEmpty
                canTrap = canTrap || value.canTrapItself || value.calledHelpers.contains(next)
                pending += value.calledHelpers
            }
            return HelperFacts(reads: reads, canTrap: canTrap, asksEnabledness: asksEnabledness)
        }
    }
}

/// Member calls written one after another at the top of an action, `try bell.press(); try chime.hear()`.
///
/// A step that says no must leave the model as it was, so every `try #when` comes before the
/// step's first assignment. A member's checks come first in its own action, but a second call's
/// checks would run after the first call has changed the model. They may run first instead,
/// before every earlier call's body, when that cannot change what happens: they read no field an
/// earlier call writes (whole fields: a member is one field, a linked member's queue is one), and
/// no earlier call can stop the program between its checks and the next call's. The step is then
/// all the checks, in the order written, and then all the bodies. Anything else is refused at the
/// call, which the author can write first.
struct CallOrder {
    struct Call {
        /// The call carried into the holder: its arguments bound, the member's action, then the
        /// holder's `@Outputs(of:)` method for each output.
        let statements: [Stmt]
        /// `bell.press()`, as a message names it.
        let text: String
        let span: SourceSpan
    }

    let reader: StmtReader
    /// The holder's fields by position, as a message names them.
    let fields: [String]

    func order(_ row: [Call]) throws(Refusal) -> [Stmt] {
        guard row.count > 1 else { return row.flatMap(\.statements) }
        var checks: [Stmt] = [], bodies: [Stmt] = []
        // What the calls before the current one do after their checks.
        var written: [(field: Int, by: Call)] = []
        var trap: (call: Call, span: SourceSpan)?
        for call in row {
            guard call.statements.contains(where: \.refuses) else {
                // A call that cannot say no keeps its place: its arguments read the model as the
                // calls before it left it.
                bodies += call.statements
                record(call.statements, of: call, &written, &trap)
                continue
            }
            let first = call.statements.prefix { statement in
                switch statement {
                case .when, .assertion, .local, .pick: true
                // A request to a service is done where it is written, like a write.
                case .assign, .branch, .send, .request: false
                }
            }
            let rest = Array(call.statements.dropFirst(first.count))
            if let earlier = written.first?.by ?? trap?.call {
                if rest.contains(where: \.refuses) {
                    throw Refusal(message: "`\(call.text)` can say no after its first lines (inside an `if`, or in the "
                        + "method that takes its outputs), so its checks cannot run before `\(earlier.text)`. "
                        + "Call `\(call.text)` first.", span: call.span)
                }
                let reads = read(Array(first))
                if let clash = written.first(where: { reads.contains($0.field) }) {
                    throw Refusal(message: "`\(call.text)` checks `\(name(clash.field))`, which `\(clash.by.text)` changes "
                        + "before it, so its checks cannot run first. Call `\(call.text)` first, or check it in two steps.",
                        span: call.span)
                }
                if let trap {
                    throw Refusal(message: "`\(trap.call.text)` can stop the program after its checks, so the checks of "
                        + "`\(call.text)` cannot run before it. Call `\(call.text)` first.", span: call.span)
                }
            }
            checks += first
            bodies += rest
            record(rest, of: call, &written, &trap)
        }
        return checks + bodies
    }

    private func record(_ statements: [Stmt], of call: Call, _ written: inout [(field: Int, by: Call)],
                        _ trap: inout (call: Call, span: SourceSpan)?) {
        for field in Set(statements.flatMap(\.writtenFields)).sorted() where !written.contains(where: { $0.field == field }) {
            written.append((field, call))
        }
        if trap == nil, let statement = statements.first(where: { $0.containsAssertion || $0.expressions.contains(where: canTrap) }) {
            trap = (call, statement.span)
        }
    }

    /// The fields `statements` read, through the helpers they call.
    private func read(_ statements: [Stmt]) -> Set<Int> {
        var result: Set<Int> = []
        for expression in statements.flatMap(\.expressions) {
            result.formUnion(expression.readFields)
            for helper in expression.calledHelpers {
                // A specialization first met in this action has no precomputed read set yet.
                guard reader.helpers.indices.contains(helper) else { return Set(fields.indices) }
                result.formUnion(reader.helpers[helper].reads)
            }
        }
        return result
    }

    private func canTrap(_ expression: Expr) -> Bool {
        expression.canTrapItself || expression.calledHelpers.contains { index in
            // A helper the reader has no facts for is taken to trap.
            !reader.helpers.indices.contains(index) || reader.helpers[index].canTrap
        }
    }

    private func name(_ field: Int) -> String { fields.indices.contains(field) ? fields[field] : "field \(field)" }
}

private extension Stmt {
    var containsAssertion: Bool {
        switch self {
        case .assertion: true
        case .branch(_, let yes, let no, _): (yes + no).contains(where: \.containsAssertion)
        default: false
        }
    }
}
