/// A temporal requirement over predicates, shared by compilation and native checking.
public enum TemporalCondition<Expression: Sendable>: Sendable {
    case always(Expression)
    case eventually(Expression)
    case alwaysEventually(Expression)
    case eventuallyAlways(Expression)
    case leadsTo(Expression, Expression)
    /// If the first predicate ever holds, the second holds at some point: `(<>first) => <>second`. A per-id claim over
    /// ids that come and go uses it, with "the id is present" first and "the id is present and its Bool is true" second.
    case eventuallyIfEver(Expression, Expression)
    case all([Self])
    indirect case conditional(Expression, then: Self, else: Self)

    public var predicates: [Expression] {
        switch self {
        case .always(let value), .eventually(let value), .alwaysEventually(let value), .eventuallyAlways(let value): [value]
        case .leadsTo(let source, let target), .eventuallyIfEver(let source, let target): [source, target]
        case .all(let conditions): conditions.flatMap(\.predicates)
        case .conditional(let predicate, let yes, let no): [predicate] + yes.predicates + no.predicates
        }
    }

    public func map<Result: Sendable>(
        _ transform: (Expression) throws -> Result
    ) rethrows -> TemporalCondition<Result> {
        switch self {
        case .always(let predicate): .always(try transform(predicate))
        case .eventually(let predicate): .eventually(try transform(predicate))
        case .alwaysEventually(let predicate): .alwaysEventually(try transform(predicate))
        case .eventuallyAlways(let predicate): .eventuallyAlways(try transform(predicate))
        case .leadsTo(let source, let target): .leadsTo(try transform(source), try transform(target))
        case .eventuallyIfEver(let trigger, let target): .eventuallyIfEver(try transform(trigger), try transform(target))
        case .all(let conditions): .all(try conditions.map { try $0.map(transform) })
        case .conditional(let predicate, let yes, let no):
            .conditional(try transform(predicate), then: try yes.map(transform), else: try no.map(transform))
        }
    }
}

extension TemporalCondition: Equatable where Expression: Equatable {}
extension TemporalCondition: Hashable where Expression: Hashable {}

extension TemporalCondition: CustomStringConvertible where Expression: CustomStringConvertible {
    public var description: String {
        switch self {
        case .always(let predicate): "[](\(predicate))"
        case .eventually(let predicate): "<>(\(predicate))"
        case .alwaysEventually(let predicate): "[]<>(\(predicate))"
        case .eventuallyAlways(let predicate): "<>[](\(predicate))"
        case .leadsTo(let source, let target): "(\(source) ~> \(target))"
        case .eventuallyIfEver(let trigger, let target): "(<>(\(trigger)) => <>(\(target)))"
        case .all(let conditions): conditions.isEmpty ? "TRUE" : "(" + conditions.map(\.description).joined(separator: " /\\ ") + ")"
        case .conditional(let predicate, let yes, let no): "(IF \(predicate) THEN \(yes) ELSE \(no))"
        }
    }
}
