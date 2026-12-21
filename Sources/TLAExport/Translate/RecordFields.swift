import SwiftTLACheckedModel

extension TLA {
    /// Record selectors are string keys. Keep the key even when the TLA+
    /// lexer would read the field as a fairness operator, as in WF_count.
    static func reading(_ value: TLA, _ field: String) -> TLA {
        let key = Name.unescaped(field)
        if let name = TLAName(field: key) { return .field(value, name) }
        return .apply(value, [.string(key)])
    }

    static func replacing(_ value: TLA, _ field: String, _ replacement: TLA) -> TLA {
        let key = Name.unescaped(field)
        if let name = TLAName(field: key) { return .except(value, field: name, replacement) }
        return .except(value, index: .string(key), replacement)
    }
}

extension ModelType.Record {
    /// A record set has stricter syntax than a record literal. For example,
    /// IF is a field in a record literal but starts an expression in a domain.
    var fieldNamesForSet: [TLAName]? {
        let labels = fields.compactMap { TLAName(Name.unescaped($0.name)) }
        return labels.count == fields.count ? labels : nil
    }
}

extension Translator {
    func record(_ fields: [(String, TLA)]) -> TLA {
        guard !fields.isEmpty else { return .tuple([]) }
        let labels = fields.compactMap { TLAName(field: Name.unescaped($0.0)) }
        if labels.count == fields.count { return .record(Array(zip(labels, fields.map(\.1)))) }

        // Like a dictionary literal, a record evaluates every operand once.
        // A lazy function would lose a failure in a field that nobody reads.
        needsTLC()
        let pairs = fields.map { TLA.infix(.functionPair, .string(Name.unescaped($0.0)), $0.1) }
        return pairs.dropFirst().reduce(pairs[0]) { .infix(.functionMerge, $0, $1) }
    }
}
