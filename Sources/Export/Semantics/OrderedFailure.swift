import TLAPlusSyntax

/// A safety condition may also say which arithmetic expression failed. The
/// tuple is read only when the condition is false, so it can use the operands
/// of the failing operation without evaluating any expression after it.
enum OrderedFailure: Sendable {
    case record(ExprSyntax, complete: Bool = true, writes: ExprSyntax? = nil)
    case unordered

    static func overflow(_ operation: String, _ operands: [TLA]) -> OrderedFailure {
        .record(TLA.tuple([.string("integerOverflow." + operation), .tuple(operands)]).syntax)
    }

    /// The empty operation is a different failure (such as a failed assertion).
    var value: TLA {
        switch self {
        case .record(let syntax, _, _): TLA(syntax, .open)
        case .unordered: Self.other
        }
    }

    /// A startup probe can print a record only if every possible trap has a payload.
    var complete: Bool {
        if case .record(_, let complete, _) = self { return complete }
        return false
    }

    var writes: TLA? {
        guard case .record(_, _, let writes?) = self else { return nil }
        return TLA(writes, .open)
    }

    /// Keep a tuple in statement order. Two writes to the same field both count.
    func after(_ writes: [TLA]) -> OrderedFailure {
        guard !writes.isEmpty, case .record(let syntax, let complete, _) = self else { return self }
        return .record(syntax, complete: complete, writes: TLA.tuple(writes).syntax)
    }

    static var other: TLA { .tuple([.string(""), .tuple([])]) }

    static func either(_ test: TLA, _ yes: OrderedFailure?, _ no: OrderedFailure?) -> OrderedFailure? {
        if case .unordered = yes { return .unordered }
        if case .unordered = no { return .unordered }
        guard yes != nil || no != nil else { return nil }
        let writes: TLA? = yes?.writes == nil && no?.writes == nil ? nil
            : .ifThenElse(test, yes?.writes ?? .tuple([]), no?.writes ?? .tuple([]))
        return .record(TLA.ifThenElse(test, yes?.value ?? other, no?.value ?? other).syntax,
            complete: yes?.complete == true && no?.complete == true, writes: writes?.syntax)
    }

    func binding(_ name: TLAName, _ value: TLA) -> OrderedFailure {
        switch self {
        case .record: .record(TLA.letIn(name, value, self.value).syntax, complete: complete,
            writes: writes.map { TLA.letIn(name, value, $0).syntax })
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
