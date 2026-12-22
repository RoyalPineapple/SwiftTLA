import SwiftTLACheckedModel
import SwiftTLAIntegerEncoding

extension Translator {
    func caseValue(_ item: ModelType.Enumeration.Case, of family: ModelType.Enumeration) -> TLA {
        switch item.encoding {
        case .modelValue:
            guard let symbol = names.modelValueSymbols[item.text] else { preconditionFailure("Names declares a symbol for every model-value case") }
            return .name(symbol)
        case .string: return .string(item.text)
        case .integer(let number):
            needsIntegers()
            return words == nil ? .int(number) : ConfiguredInteger.word(number)
        }
    }

    /// The sentinel check must come first. A model value has no DOMAIN.
    /// For a projection we need only identify the shape. TypeOK checks its contents too.
    func unionTest(_ value: TLA, _ family: ModelType.Enumeration, selecting index: Int? = nil) throws(ExportDefect) -> TLA {
        let alternatives = ModelType.enumeration(family).alternatives
        let selected = Set(index.map { family.cases[$0].fields[0].type.alternatives } ?? alternatives)
        var records: [ModelType.Record] = []
        var sentinels: [ModelType.Enumeration] = []
        for shape in alternatives {
            if case .record(let record) = shape { records.append(record) }
            if case .enumeration(let sentinel) = shape { sentinels.append(sentinel) }
        }
        var result = TLA.bool(false)
        var seen: Set<Set<String>> = []
        for record in records.reversed() where selected.contains(.record(record)) {
            let keys = Set(record.fields.map(\.name))
            guard seen.insert(keys).inserted else { continue }
            let matches = TLA.infix(.equal, .prefix(.domain, value), .set(record.fields.map { .string(Name.unescaped($0.name)) }))
            // For a literal initial choice with identical keys, only the common fields
            // have one type TLC can test. Swift checked every payload at construction.
            let peers = records.filter { Set($0.fields.map(\.name)) == keys }
            let common = record.fields.filter { field in peers.allSatisfy { $0.fields.contains(field) } }
            let contents = try index == nil && !common.isEmpty
                ? belongs(value, to: .record(.init(name: record.name, fields: common))) : TLA.bool(true)
            result = .ifThenElse(matches, contents, result)
        }
        for sentinel in sentinels.reversed() {
            for item in sentinel.cases.reversed() {
                let matches = TLA.infix(.equal, value, caseValue(item, of: sentinel))
                result = .ifThenElse(matches, .bool(selected.contains(.enumeration(sentinel))), result)
            }
        }
        return result
    }
}

extension Expr {
    /// The optional view of a union: if this case is present, its payload, otherwise nil.
    var unionProjection: Expr? {
        guard case .conditional(let test, let some, let none) = kind, case .none = none.kind,
            case .isCase(let value, let index) = test.kind, case .enumeration(let family) = value.type, family.isUnion,
            case .apply(.optionalSome, let parts) = some.kind, case .caseField(let base, let selected, _) = parts[0].kind,
            base == value, selected == index else { return nil }
        return parts[0]
    }
}
