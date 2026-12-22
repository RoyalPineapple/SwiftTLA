import SwiftTLACheckedModel

/// A comparison run's validated class map, bound to the exact checked model.
/// Store a class in the original role variable. The unchanged sequencer reads its witness
/// and computes each concrete successor, including the complete output batch. Only the
/// committed member assignment is mapped back to a class. This also keeps the independent
/// take without a room check, every fairness operator and the handler's payload binding.
package struct LinkedEncoding: Sendable {
    package indirect enum Scalar: Hashable, Sendable {
        case int(Int)
        case bool(Bool)
        case record([Scalar])
        case sequence([Scalar])
        case message(String, [Scalar])

        func literal(for type: ModelType) -> TLA? {
            switch (self, type) {
            case (.int(let value), .int): return Int32(exactly: value) == nil ? nil : .int(value)
            case (.bool(let value), .bool): return .bool(value)
            case (.record(let values), .record(let record)) where !record.isTuple:
                return Self.recordLiteral(values, record.fields)
            case (.sequence(let values), .array(let element)):
                let items = values.compactMap { $0.literal(for: element) }
                return items.count == values.count ? .tuple(items) : nil
            case (.message(let name, let values), .enumeration(let declaration)):
                guard declaration.tagged, declaration.tagField == nil,
                      let item = declaration.cases.first(where: { $0.name == name }),
                      let tag = TLAName(item.text), values.count == item.fields.count,
                      let payload = Self.recordLiteral(values, item.fields) else { return nil }
                return .record([(tag, values.isEmpty ? .tuple([]) : payload)])
            default: return nil
            }
        }

        private static func recordLiteral(_ values: [Scalar], _ fields: [ModelType.Record.Field]) -> TLA? {
            guard values.count == fields.count else { return nil }
            var parts: [(TLAName, TLA)] = []
            for (field, value) in zip(fields, values) {
                guard let name = TLAName(field.name), let part = value.literal(for: field.type) else { return nil }
                parts.append((name, part))
            }
            return .record(parts)
        }
    }

    package struct Row: Hashable, Sendable {
        let values: [Scalar]
        let block: Int

        package init(values: [Scalar], block: Int) {
            self.values = values
            self.block = block
        }
    }

    let model: Model
    private let records: [Int: [(state: TLA, block: Int)]]

    /// Without an explicit selection of state checks the full temporal search remains concrete.
    package init?(model: Model, rows: [String: [Row]], stateChecksOnly: Bool = false) {
        guard model.settings.isEmpty, model.pools.isEmpty, stateChecksOnly || model.temporals.isEmpty,
              model.refinements.isEmpty, model.symmetries.isEmpty, !rows.isEmpty else { return nil }
        var result: [Int: [(state: TLA, block: Int)]] = [:]
        for (role, entries) in rows {
            guard let index = model.fields.firstIndex(where: { $0.name.swift == "$" + role }),
                  case .record(let record) = model.fields[index].type, case .value = model.fields[index].start,
                  model.fields.contains(where: { $0.name.swift == "$" + role + ".inbox" }),
                  Set(entries.map(\.values)).count == entries.count else { return nil }
            let blocks = Set(entries.map(\.block))
            guard !blocks.isEmpty, blocks.count < entries.count, blocks == Set(0..<blocks.count) else { return nil }
            for entry in entries {
                guard entry.values.count == record.fields.count else { return nil }
                guard let value = Scalar.record(entry.values).literal(for: .record(record)) else { return nil }
                result[index, default: []].append((value, entry.block))
            }
        }
        self.model = model
        records = result
    }

    /// A table miss must never silently select the last class.
    private var missing: TLA {
        .call(TLAName(known: "Assert"), [.bool(false), .string("Linked state outside validated relation")])
    }

    func encode(_ concrete: TLA, field: Int) -> TLA {
        guard let rows = records[field] else { return concrete }
        return rows.reversed().reduce(missing) { other, row in
            .ifThenElse(.infix(.equal, concrete, row.state), .int(row.block), other)
        }
    }

    func decode(_ variable: TLA, field: Int) -> TLA {
        guard let rows = records[field] else { return variable }
        var seen: Set<Int> = []
        let witnesses = rows.filter { seen.insert($0.block).inserted }
        return witnesses.reversed().reduce(missing) { other, row in
            .ifThenElse(.infix(.equal, variable, .int(row.block)), row.state, other)
        }
    }
}
