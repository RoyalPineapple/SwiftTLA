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
    /// `let name = service.request(...)`: a request on a `@Service` property that the service answers inside the step.
    /// A check reads it as `pick`: each of the replies continues the body. A running model takes the gateway's reply.
    /// A request that replies with nothing has no name and no replies, and changes nothing a check sees; no refusal may
    /// follow it, since the service already did what was asked.
    case request(LocalID?, Expr?, SourceSpan)
    /// `let name = value`.
    case local(LocalID, Expr, SourceSpan)
    /// `if condition { ... } else { ... }`.
    case branch(Expr, then: [Stmt], else: [Stmt], SourceSpan)

    public var span: SourceSpan {
        switch self {
        case .when(_, let span), .assertion(_, let span), .assign(_, _, let span), .local(_, _, let span),
            .pick(_, _, let span), .request(_, _, let span), .send(_, _, let span), .branch(_, _, _, let span): span
        }
    }
}

extension Stmt {
    /// A later statement may be reached through both arms of a checked process decision.
    package var assertionSites: Set<SourceSpan> {
        switch self {
        case .assertion(_, let span): [span]
        case .branch(_, let yes, let no, _): Set((yes + no).flatMap(\.assertionSites))
        case .assign, .send, .local, .when, .pick, .request: []
        }
    }
}

/// Where a step puts a message: a linked requirement that its owner resolves to a mailbox, or a queue in the state
/// (a field, and the path through records to the queue inside it).
public enum MessageDestination: Hashable, Sendable {
    case requirement(String)
    case queue(FieldID, path: [Int])
}

extension Stmt {
    /// The most messages `body` puts at each destination, over every way through it: statements in order add up, and
    /// an `if` counts its larger arm. A step waits until each destination has room for this many, and the generated
    /// `_sends` reports the same counts, so the check and the running actors agree on when a step may run.
    package static func mostMessages(in body: [Stmt]) -> [MessageDestination: Int] {
        var most: [MessageDestination: Int] = [:]
        for statement in body {
            switch statement {
            case .send(let requirement, _, _):
                most[.requirement(requirement), default: 0] += 1
            case .assign(let field, let value, _):
                most.merge(value.appends(to: field, at: []), uniquingKeysWith: +)
            case .branch(_, let yes, let no, _):
                most.merge(mostMessages(in: yes).merging(mostMessages(in: no), uniquingKeysWith: max), uniquingKeysWith: +)
            case .when, .assertion, .pick, .request, .local:
                break
            }
        }
        return most
    }
}

extension Stmt {
    /// The messages `body` removes from the front of each queue before anything else can happen: removals in its
    /// top-level statements, as a queue's take makes. A step that takes from a queue it also sends to has that much
    /// more room.
    package static func takes(in body: [Stmt]) -> [MessageDestination: Int] {
        var taken: [MessageDestination: Int] = [:]
        for case .assign(let field, let value, _) in body {
            taken.merge(value.removals(from: field, at: []), uniquingKeysWith: +)
        }
        return taken
    }
}

extension Expr {
    fileprivate func removals(from field: FieldID, at path: [Int]) -> [MessageDestination: Int] {
        switch kind {
        case .apply(.arrayRemovingFirst, let operands) where operands.count == 1:
            return operands[0].removals(from: field, at: path).merging([.queue(field, path: path): 1], uniquingKeysWith: +)
        case .recordWith(let base, let index, let value):
            return base.removals(from: field, at: path).merging(value.removals(from: field, at: path + [index]), uniquingKeysWith: +)
        default:
            return [:]
        }
    }

    /// The most messages this value, written to `field`, appends to each queue inside it at `path` and below.
    fileprivate func appends(to field: FieldID, at path: [Int]) -> [MessageDestination: Int] {
        switch kind {
        case .apply(.arrayAppending, let operands) where operands.count == 2:
            return operands[0].appends(to: field, at: path).merging([.queue(field, path: path): 1], uniquingKeysWith: +)
        case .recordWith(let base, let index, let value):
            return base.appends(to: field, at: path).merging(value.appends(to: field, at: path + [index]), uniquingKeysWith: +)
        case .conditional(_, let yes, let no):
            return yes.appends(to: field, at: path).merging(no.appends(to: field, at: path), uniquingKeysWith: max)
        case .binding(_, _, let body):
            return body.appends(to: field, at: path)
        default:
            return [:]
        }
    }
}
