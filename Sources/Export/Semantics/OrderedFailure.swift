import TLAPlusSyntax

/// A safety condition may also say which arithmetic expression failed. The
/// tuple is read only when the condition is false, so it can use the operands
/// of the failing operation without evaluating any expression after it.
enum OrderedFailure: Sendable {
    case record(ExprSyntax)
    case unordered

    static func overflow(_ operation: String, _ operands: [TLA]) -> OrderedFailure {
        .record(TLA.tuple([.string(operation), .tuple(operands)]).syntax)
    }

    /// The empty operation is a different failure (such as a failed assertion).
    var value: TLA {
        switch self {
        case .record(let syntax): TLA(syntax, .open)
        case .unordered: Self.other
        }
    }

    static var other: TLA { .tuple([.string(""), .tuple([])]) }

    static func either(_ test: TLA, _ yes: OrderedFailure?, _ no: OrderedFailure?) -> OrderedFailure? {
        if case .unordered = yes { return .unordered }
        if case .unordered = no { return .unordered }
        guard yes != nil || no != nil else { return nil }
        return .record(TLA.ifThenElse(test, yes?.value ?? other, no?.value ?? other).syntax)
    }

    func binding(_ name: TLAName, _ value: TLA) -> OrderedFailure {
        switch self {
        case .record: .record(TLA.letIn(name, value, self.value).syntax)
        case .unordered: .unordered
        }
    }
}

extension TLA {
    func reporting(_ failure: OrderedFailure?) -> TLA {
        var result = self
        result.failure = failure
        return result
    }
}
