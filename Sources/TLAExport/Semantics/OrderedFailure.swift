import TLAPlusSyntax

/// A safety condition may also say which arithmetic expression failed. The
/// tuple is read only when the condition is false, so it can use the operands
/// of the failing operation without evaluating any expression after it.
enum OrderedFailure: Sendable {
    case record(ExprSyntax, complete: Bool = true, writes: ExprSyntax? = nil, sites: ExprSyntax? = nil)
    /// A set of reports, one per failing nondeterministic alternative.
    case alternatives(ExprSyntax)
    case unordered

    static func overflow(_ operation: String, _ operands: [TLA]) -> OrderedFailure {
        .record(TLA.tuple([.string("integerOverflow." + operation), .tuple(operands)]).syntax)
    }

    /// The empty operation is a different failure (such as a failed assertion).
    var value: TLA {
        switch self {
        case .record(let syntax, _, _, _): TLA(syntax, .open)
        case .unordered, .alternatives: Self.other
        }
    }

    var reports: TLA {
        switch self {
        case .unordered: .set([])
        case .alternatives(let syntax): TLA(syntax, .open)
        case .record:
            .set([.record([(TLAName(known: "sites"), sites ?? .tuple([])), (TLAName(known: "payload"), value),
                           (TLAName(known: "values"), writes ?? .tuple([]))])])
        }
    }

    /// A startup probe can print a record only if every possible trap has a payload.
    var complete: Bool {
        if case .record(_, let complete, _, _) = self { return complete }
        return false
    }

    var writes: TLA? {
        guard case .record(_, _, let writes?, _) = self else { return nil }
        return TLA(writes, .open)
    }

    var sites: TLA? {
        guard case .record(_, _, _, let sites?) = self else { return nil }
        return TLA(sites, .open)
    }

    /// The branch path and position in the ordered writes identify an assignment
    /// even when the same field receives the same value twice. Values stay in the
    /// separate before tuple so the comparison can distinguish equal writers.
    func after(_ writes: [(target: Int, value: TLA)], target: Int?, action: Int, branch: [Int], choices: [TLA]) -> OrderedFailure {
        guard case .record(let syntax, let complete, _, _) = self else { return self }
        let sites = target.map { field in
            let prefix = writes.enumerated().map { index, write in
                TLA.record([(TLAName(known: "binding"), .int(index)), (TLAName(known: "target"), .int(write.target))])
            }
            return TLA.record([
                (TLAName(known: "action"), .int(action)), (TLAName(known: "choices"), .tuple(choices)),
                (TLAName(known: "branch"), .tuple(branch.map(TLA.int))), (TLAName(known: "site"), .int(writes.count)),
                (TLAName(known: "target"), .int(field)), (TLAName(known: "before"), .tuple(prefix))
            ])
        }
        let values = writes.isEmpty ? nil : TLA.tuple(writes.map(\.value)).syntax
        return .record(syntax, complete: complete, writes: values, sites: sites?.syntax)
    }

    static var other: TLA { .tuple([.string(""), .tuple([])]) }

    static func either(_ test: TLA, _ yes: OrderedFailure?, _ no: OrderedFailure?) -> OrderedFailure? {
        if case .unordered = yes { return .unordered }
        if case .unordered = no { return .unordered }
        guard yes != nil || no != nil else { return nil }
        switch (yes, no) {
        case (.alternatives, _), (_, .alternatives):
            return .alternatives(TLA.ifThenElse(test, yes?.reports ?? .set([]), no?.reports ?? .set([])).syntax)
        default: break
        }
        func selected(_ a: TLA?, _ b: TLA?) -> ExprSyntax? {
            guard a != nil || b != nil else { return nil }
            return TLA.ifThenElse(test, a ?? .tuple([]), b ?? .tuple([])).syntax
        }
        return .record(TLA.ifThenElse(test, yes?.value ?? other, no?.value ?? other).syntax,
            complete: yes?.complete == true && no?.complete == true, writes: selected(yes?.writes, no?.writes),
            sites: selected(yes?.sites, no?.sites))
    }

    func binding(_ name: TLAName, _ value: TLA) -> OrderedFailure {
        switch self {
        case .record: .record(TLA.letIn(name, value, self.value).syntax, complete: complete,
            writes: writes.map { TLA.letIn(name, value, $0).syntax }, sites: sites.map { TLA.letIn(name, value, $0).syntax })
        case .alternatives: .alternatives(TLA.letIn(name, value, reports).syntax)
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
