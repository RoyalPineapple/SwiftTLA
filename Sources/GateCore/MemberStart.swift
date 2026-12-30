import SwiftTLACheckedModel

extension Held {
    /// Each choice binds a field of the same record. Mapping from the last
    /// binding outwards builds their product, including nested owned starts.
    func start(in scope: inout Scope, at span: SourceSpan, allowChoices: Bool) throws(Refusal) -> Model.Start {
        try scope.block { (scope: inout Scope) throws(Refusal) -> Model.Start in
            let model = member.model
            // A member's record does not exist until all of its values are bound.
            // Read prior choices and computed values from their lexical bindings.
            let referenced = Set(model.fields.flatMap { $0.start.input.readFields })
            let order: [Int]
            if referenced.isEmpty {
                order = Array(model.fields.indices)
            } else {
                guard referenced.allSatisfy({ member.positions[$0] != nil }),
                      let sorted = model.initialOrder(reads: model.helperReads, queries: Model.helperQueries(model.helpers)) else {
                    throw Refusal(message: "A starting value must read only earlier stored values.", span: span)
                }
                order = sorted.map(\.index)
            }
            var values = [Expr?](repeating: nil, count: model.fields.count)
            var bindings: [(LocalID, Model.Start)] = []
            for index in order where member.positions[index] != nil {
                let field = model.fields[index]
                let input = carried(field.start.input, initial: values, &scope)
                if case .value = field.start, !referenced.contains(index) {
                    values[index] = input
                    continue
                }
                let id = scope.bind("initial", field.type, at: field.span)
                values[index] = .local(id, field.type, at: field.span)
                switch field.start {
                case .value: bindings.append((id, .value(input)))
                case .anyOf:
                    guard allowChoices else {
                        throw Refusal(message: "A dynamically inserted copy needs a single starting value.", span: span)
                    }
                    bindings.append((id, .anyOf(input)))
                }
            }
            do throws(Expr.Malformed) {
                var records = try Expr.record(member.record, values.compactMap { $0 }, at: span)
                for (id, binding) in bindings.reversed() {
                    guard case .anyOf(let domain) = binding else {
                        records = .binding(id, value: binding.input, body: records, at: span)
                        continue
                    }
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
                if case .set = records.type { return .anyOf(records) }
                return .value(records)
            } catch {
                throw Refusal(message: error.description, span: span)
            }
        }
    }
}
