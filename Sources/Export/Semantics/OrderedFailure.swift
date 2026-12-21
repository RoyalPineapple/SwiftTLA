import TLAPlusSyntax

/// A safety condition may also say which arithmetic expression failed. The
/// tuple is read only when the condition is false, so it can use the operands
/// of the failing operation without evaluating any expression after it.
enum OrderedFailure: Sendable {
    case record(ExprSyntax, complete: Bool = true)
    case unordered

    static func overflow(_ operation: String, _ operands: [TLA]) -> OrderedFailure {
        .record(TLA.tuple([.string("integerOverflow." + operation), .tuple(operands)]).syntax)
    }

    /// The empty operation is a different failure (such as a failed assertion).
    var value: TLA {
        switch self {
        case .record(let syntax, _): TLA(syntax, .open)
        case .unordered: Self.other
        }
    }

    /// A startup probe can print a record only if every possible trap has a payload.
    var complete: Bool {
        if case .record(_, let complete) = self { return complete }
        return false
    }

    static var other: TLA { .tuple([.string(""), .tuple([])]) }

    static func either(_ test: TLA, _ yes: OrderedFailure?, _ no: OrderedFailure?) -> OrderedFailure? {
        if case .unordered = yes { return .unordered }
        if case .unordered = no { return .unordered }
        guard yes != nil || no != nil else { return nil }
        return .record(TLA.ifThenElse(test, yes?.value ?? other, no?.value ?? other).syntax,
            complete: yes?.complete == true && no?.complete == true)
    }

    func binding(_ name: TLAName, _ value: TLA) -> OrderedFailure {
        switch self {
        case .record: .record(TLA.letIn(name, value, self.value).syntax, complete: complete)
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
