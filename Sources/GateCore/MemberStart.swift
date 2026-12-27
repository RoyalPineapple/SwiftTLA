import SwiftTLACheckedModel

extension Held {
    /// Each choice binds a field of the same record. Mapping from the last
    /// binding outwards builds their product, including nested owned starts.
    func start(in scope: inout Scope, at span: SourceSpan, allowChoices: Bool) throws(Refusal) -> Model.Start {
        try scope.block { (scope: inout Scope) throws(Refusal) -> Model.Start in
            var values: [Expr] = []
            var choices: [(LocalID, Expr)] = []
            for (index, field) in member.model.fields.enumerated() where member.positions[index] != nil {
                switch field.start {
                case .value(let value):
                    values.append(carried(value, &scope))
                case .anyOf(let input):
                    guard allowChoices else {
                        throw Refusal(message: "A member that starts with `#anyOf` is not exported to TLA+ yet.", span: span)
                    }
                    let domain = carried(input, &scope)
                    let id = scope.bind("initial", field.type, at: field.span)
                    values.append(.local(id, field.type, at: field.span))
                    choices.append((id, domain))
                }
            }
            do throws(Expr.Malformed) {
                var records = try Expr.record(member.record, values, at: span)
                guard !choices.isEmpty else { return .value(records) }
                for (id, domain) in choices.reversed() {
                    let members: Expr
                    switch domain.type {
                    case .array: members = try .apply(.arrayElements, [domain], at: span)
                    case .range: members = try .apply(.rangeMembers, [domain], at: span)
                    default: members = domain
                    }
                    let mapped = try Expr.mapped(id, over: members, body: records, at: span)
                    if case .set = records.type {
                        records = try .apply(.setFlatten, [mapped], at: span)
                    } else {
                        records = mapped
                    }
                }
                return .anyOf(records)
            } catch {
                throw Refusal(message: error.description, span: span)
            }
        }
    }
}
