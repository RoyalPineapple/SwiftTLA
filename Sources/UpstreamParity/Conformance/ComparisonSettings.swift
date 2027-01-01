import SwiftTLA
import SwiftTLACheckedModel

typealias Literal = SwiftTLACheckedModel.Expr

extension CheckedModel {
    /// A generated configuration projects each setting by its formal name: the Swift property name, or the
    /// @TLAName the author gave it. Match names before interpreting values.
    func configured(with parameters: TLAStateProjection) throws -> CheckedModel {
        let values = Dictionary(parameters.entries.map { ($0.token.description, $0.value) }) { first, _ in first }
        func token(_ setting: CheckedModel.Setting) -> String? {
            [setting.name.swift, setting.name.tla].compactMap { $0 }.first { values[$0] != nil }
        }
        guard values.count == parameters.entries.count, values.count == settings.count,
              Set(settings.compactMap(token)).count == settings.count else {
            throw EvidenceFormatError.invalidField(record: name.swift, field: "configuration parameters")
        }
        if settings.isEmpty { return self }
        return try bindingSettings { setting in
            guard let value = token(setting).flatMap({ values[$0] }) else {
                throw EvidenceFormatError.invalidField(record: name.swift, field: setting.name.swift)
            }
            return try value.literal(of: setting.type, at: setting.span)
        }
    }
}

extension ModelType.Enumeration.Case {
    var formalValue: TLAValue {
        switch encoding {
        case .modelValue: .constant(text)
        case .string: .string(text)
        case .integer(let value): .int(value)
        }
    }
}

extension TLAValue {
    /// Keep a typed configuration as data. Punctuation inside strings and model
    /// values must never be treated as Swift source or TLA+ syntax.
    private func invalid(_ type: ModelType, at span: SourceSpan) -> EvidenceFormatError {
        .invalidField(record: span.file, field: "configuration value of type \(type)")
    }

    func literal(of type: ModelType, at span: SourceSpan, missing: TLAValue? = nil) throws -> Literal {
        switch (self, type) {
        case (_, .optional(let wrapped)):
            guard let missing else { throw invalid(type, at: span) }
            if self == missing { return try .none(wrapped, at: span) }
            return try .apply(.optionalSome, [literal(of: wrapped, at: span)], at: span)
        case (.constant(let value), .key(let name)): return .keyValue(.modelValue(value), of: name, at: span)
        case (.int(let value), .key(let name)): return .keyValue(.int(value), of: name, at: span)
        case (.string(let value), .key(let name)): return .keyValue(.string(value), of: name, at: span)
        case (.bool(let value), .bool): return .bool(value, at: span)
        case (.int(let value), .int): return .int(value, at: span)
        case (.string(let value), .string): return .string(value, at: span)
        case (_, .enumeration(let family)) where !family.tagged && !family.isUnion:
            guard let index = family.cases.firstIndex(where: { $0.formalValue == self }) else { throw invalid(type, at: span) }
            return try .enumCase(family, index, at: span)
        case (.set(let values), .set(let element)):
            return try .setLiteral(values.sorted().map { try $0.literal(of: element, at: span) }, of: element, at: span)
        case (.tuple(let values), .array(let element)):
            return try .arrayLiteral(values.map { try $0.literal(of: element, at: span) }, of: element, at: span)
        case (.function(let values), .dictionary(let key, let value)), (.function(let values), .totalMap(let key, let value)):
            let pairs = try values.sorted { $0.key < $1.key }.map {
                (key: try $0.key.literal(of: key, at: span), value: try $0.value.literal(of: value, at: span, missing: missing))
            }
            let entries = try Literal.dictionaryLiteral(pairs, key: key, value: value, at: span)
            if case .totalMap = type { return try .apply(.fixedDomain, [entries], at: span) }
            return entries
        case (.record(let record), .record(let declared)):
            guard declared.fields.count == record.fields.count else { throw invalid(type, at: span) }
            let fields = try declared.fields.map { field in
                guard let value = record.value(named: Name.unescaped(field.name)) else { throw invalid(type, at: span) }
                return try value.literal(of: field.type, at: span)
            }
            return try .record(declared, fields, at: span)
        default: throw invalid(type, at: span)
        }
    }
}

extension Literal.KeyValue {
    var formalValue: TLAValue {
        switch self {
        case .modelValue(let atom): .constant(atom)
        case .int(let number): .int(number)
        case .string(let text): .string(text)
        }
    }
}

extension CheckedModel {
    /// Renaming keys must leave each configuration value and each key type's
    /// domain unchanged. Keep every literal named by the model itself fixed.
    func keyClasses(in settings: TLAStateProjection?) -> [[String]] {
        guard !keyParameters.isEmpty, symmetries.isEmpty, refinements.isEmpty, let settings else { return [] }
        let domains = keyDomains.values.map { Set($0.map(\.formalValue)) }
        let keys = domains.filter { members in
            members.allSatisfy { if case .constant = $0 { true } else { false } }
        }.reduce(into: Set<TLAValue>()) { $0.formUnion($1) }
        let configuration = settings.entries.map(\.value) + domains.map(TLAValue.set)
        return TLAValue.interchangeableClasses(of: keys, configuration: configuration, fixed: modelValueNames)
            .map { $0.map(\.description) }
    }
}
