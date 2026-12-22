extension ModelType {
    /// An order-dependent choice also observes keys nested in other values.
    var containsKey: Bool {
        switch self {
        case .key: true
        case .set(let element), .array(let element), .optional(let element): element.containsKey
        case .dictionary(let key, let value), .totalMap(let key, let value): key.containsKey || value.containsKey
        case .record(let record): record.fields.contains { $0.type.containsKey }
        case .enumeration(let family): family.cases.contains { $0.fields.contains { $0.type.containsKey } }
        case .bool, .int, .string, .identifier, .range, .recursiveEnum: false
        }
    }
}

extension Model {
    /// Each configured key occurs in a setting, possibly inside a sequence,
    /// a record, a set or either side of a dictionary entry.
    package var keyDomains: [String: Set<Expr.KeyValue>] {
        guard !keyParameters.isEmpty else { return [:] }
        var domains: [String: Set<Expr.KeyValue>] = [:]
        func visit(_ value: Expr) {
            if case .key(let name) = value.type, case .keyValue(let atom) = value.kind {
                domains[name, default: []].insert(atom)
            }
            value.children.forEach(visit)
        }
        for setting in settings { if let value = setting.value { visit(value) } }
        return domains
    }
}
