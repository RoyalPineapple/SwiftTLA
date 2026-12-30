extension ModelType {
    /// A nested `OneOf` contributes the shapes of both children, with no case tag.
    package var alternatives: [ModelType] {
        guard case .enumeration(let family) = self, family.isUnion else { return [self] }
        return family.cases.flatMap { $0.fields[0].type.alternatives }
    }

    /// TLC cannot compare records that have the same keys but incompatible field types.
    /// These alternatives can be enumerated as separate initial states, never compared.
    package var hasMixedRecordDomain: Bool {
        switch self {
        case .bool, .int, .string, .key, .identifier, .range, .recursiveEnum: return false
        case .enumeration(let family):
            if family.isUnion {
                let records = alternatives.compactMap { type -> Set<String>? in
                    if case .record(let record) = type { Set(record.fields.map(\.name)) } else { nil }
                }
                if Set(records).count != records.count { return true }
            }
            return family.cases.contains { $0.fields.contains { $0.type.hasMixedRecordDomain } }
        case .record(let record): return record.fields.contains { $0.type.hasMixedRecordDomain }
        case .array(let item), .set(let item), .optional(let item): return item.hasMixedRecordDomain
        case .dictionary(let key, let value), .totalMap(let key, let value): return key.hasMixedRecordDomain || value.hasMixedRecordDomain
        }
    }
}

extension Model {
    /// Collect every formal constant, including cases read only in a claim or a helper.
    package var modelValueNames: Set<String> {
        var result: Set<String> = []
        func visit(_ type: ModelType) {
            switch type {
            case .bool, .int, .string, .key, .identifier, .range, .recursiveEnum: break
            case .array(let item), .set(let item), .optional(let item): visit(item)
            case .dictionary(let key, let value), .totalMap(let key, let value):
                visit(key)
                visit(value)
            case .record(let record): record.fields.forEach { visit($0.type) }
            case .enumeration(let family):
                for item in family.cases {
                    if item.isModelValue { result.insert(item.text) }
                    for field in item.fields { visit(field.type) }
                }
            }
        }
        func expressions(_ value: Expr) {
            switch value.kind {
            case .enumCase, .allCases: visit(value.type)
            default: break
            }
            value.children.forEach(expressions)
        }
        for field in fields {
            visit(field.type)
            switch field.start {
            case .value(let value), .anyOf(let value): expressions(value)
            }
        }
        for constant in constants { expressions(constant.value) }
        for setting in settings { visit(setting.type) }
        for helper in helpers {
            helper.parameters.forEach { visit($0.type) }
            expressions(helper.value)
        }
        let operations = actions + memberOffers
        for parameter in operations.flatMap(\.parameters) + temporals.flatMap(\.parameters) {
            visit(parameter.type)
            if case .members(let members) = parameter.domain { expressions(members) }
        }
        for statement in operations.flatMap(\.body) + takes.flatMap(\.body) { statement.expressions.forEach(expressions) }
        for symmetry in symmetries { symmetry.domains.forEach(expressions) }
        for claim in claims { expressions(claim.condition) }
        for temporal in temporals { temporal.shape.conditions.forEach(expressions) }
        for refinement in refinements {
            result.formUnion(refinement.target.modelValueNames)
            (refinement.settings + refinement.fields).forEach(expressions)
        }
        return result
    }
}
