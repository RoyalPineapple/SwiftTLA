/// One statement of an action body, in the order the author wrote it.
///
/// The body keeps Swift's meaning: statements run in order and a later one sees an earlier
/// assignment. Turning a body into one TLA+ action is the export's job, not the gate's.
public indirect enum Stmt: Hashable, Sendable {
    /// `try #when(condition)`: the action is not possible unless the condition holds.
    case when(Expr, SourceSpan)
    /// `assert(condition)` is a safety check at this point, including after an assignment.
    case assertion(Expr, SourceSpan)
    /// `field = value`. A compound assignment such as `count += 1` arrives as this, with the
    /// value spelled out, which is what Swift means by it.
    case assign(FieldID, Expr, SourceSpan)
    /// A one-way send to a required linked member. Its enclosing owner resolves
    /// the named requirement to the physical inbox before exporting the model.
    case send(String, Expr, SourceSpan)
    /// `let name = try #oneOf(values)`. Each member continues the body once.
    case pick(LocalID, Expr, SourceSpan)
    /// `let name = value`.
    case local(LocalID, Expr, SourceSpan)
    /// `if condition { ... } else { ... }`.
    case branch(Expr, then: [Stmt], else: [Stmt], SourceSpan)

    public var span: SourceSpan {
        switch self {
        case .when(_, let span), .assertion(_, let span), .assign(_, _, let span), .local(_, _, let span),
            .pick(_, _, let span), .send(_, _, let span), .branch(_, _, _, let span): span
        }
    }
}

extension Stmt {
    /// A later statement may be reached through both arms of a checked process decision.
    package var assertionSites: Set<SourceSpan> {
        switch self {
        case .assertion(_, let span): [span]
        case .branch(_, let yes, let no, _): Set((yes + no).flatMap(\.assertionSites))
        case .assign, .send, .local, .when, .pick: []
        }
    }
}
