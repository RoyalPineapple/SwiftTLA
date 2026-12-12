import Foundation
import TLAPlusSyntax

@usableFromInline
enum FormalStringIdentity {
    @inlinable static func equal(_ lhs: String, _ rhs: String) -> Bool {
        // A native string knows its UTF-8 length, so names of different lengths differ without a byte walk.
        lhs.utf8.count == rhs.utf8.count && lhs.utf8.elementsEqual(rhs.utf8)
    }

    @inlinable static func less(_ lhs: String, _ rhs: String) -> Bool {
        lhs.utf8.lexicographicallyPrecedes(rhs.utf8)
    }

    @inlinable static func hash(_ value: String, into hasher: inout Hasher) {
        // Swift may hash byte-distinct canonical equivalents alike; byte equality resolves that collision.
        hasher.combine(value)
    }
}

package enum FormalStringEncoding {
    package static let prefix = "__SwiftTLA_UTF8_V1__"
    package static let declaration = "\\* SwiftTLA formal strings: utf8-v1"

    package static func declare(in source: String) -> String {
        guard source.contains(prefix), let endOfHeader = source.firstIndex(of: "\n") else { return source }
        let remainder = source[source.index(after: endOfHeader)...]
        guard !remainder.hasPrefix(declaration + "\n") else { return source }
        return String(source[...endOfHeader]) + declaration + "\n" + remainder
    }

    package static func encode(_ value: String) -> String {
        let bytes = value.utf8
        guard !bytes.allSatisfy(isLiteralASCII) || bytes.starts(with: prefix.utf8) else {
            return value
        }
        let digits = Array("0123456789ABCDEF".utf8)
        var encoded = prefix
        encoded.reserveCapacity(prefix.utf8.count + bytes.count * 2)
        for byte in bytes {
            encoded.append(Character(UnicodeScalar(digits[Int(byte >> 4)])))
            encoded.append(Character(UnicodeScalar(digits[Int(byte & 0x0F)])))
        }
        return encoded
    }

    package static func decode(_ value: String) -> String? {
        guard value.utf8.starts(with: prefix.utf8) else { return value }
        let digits = value.utf8.dropFirst(prefix.utf8.count)
        guard digits.count.isMultiple(of: 2) else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(digits.count / 2)
        var iterator = digits.makeIterator()
        while let high = iterator.next(), let low = iterator.next() {
            guard let high = hexDigit(high), let low = hexDigit(low) else { return nil }
            bytes.append(high << 4 | low)
        }
        guard let decoded = String(bytes: bytes, encoding: .utf8),
              encode(decoded).utf8.elementsEqual(value.utf8) else { return nil }
        return decoded
    }

    // Keep the standard TLA escapes, and encode the remaining control bytes as hex.
    private static func isLiteralASCII(_ byte: UInt8) -> Bool {
        (32...126).contains(byte) || byte == 9 || byte == 10 || byte == 12 || byte == 13
    }

    private static func hexDigit(_ byte: UInt8) -> UInt8? {
        switch byte {
        case 48...57: byte - 48
        case 65...70: byte - 55
        default: nil
        }
    }
}

public struct TLARecord: Hashable, Sendable {
    public struct Field: Hashable, Sendable {
        public let name: String
        public let value: TLAValue

        public init(_ name: String, _ value: TLAValue) {
            self.name = name
            self.value = value
        }

        public static func == (lhs: Self, rhs: Self) -> Bool {
            FormalStringIdentity.equal(lhs.name, rhs.name) && lhs.value == rhs.value
        }

        public func hash(into hasher: inout Hasher) {
            FormalStringIdentity.hash(name, into: &hasher)
            hasher.combine(value)
        }
    }

    public let fields: [Field]

    public init(_ fields: [Field]) {
        self.fields = fields.sorted { FormalStringIdentity.less($0.name, $1.name) }
    }

    public func value(named name: String) -> TLAValue? {
        fields.first { FormalStringIdentity.equal($0.name, name) }?.value
    }

    package func replacing(_ value: TLAValue, for name: String) -> TLARecord {
        var replaced = false
        let updated = fields.map { field -> Field in
            guard FormalStringIdentity.equal(field.name, name) else { return field }
            replaced = true
            return .init(name, value)
        }
        return TLARecord(replaced ? updated : updated + [.init(name, value)])
    }
}

extension TLARecord: ExpressibleByDictionaryLiteral {
    public init(dictionaryLiteral elements: (String, TLAValue)...) {
        self.init(elements.map { .init($0.0, $0.1) })
    }
}

public enum TLAValue: Hashable, Sendable, CustomStringConvertible {
    case int(Int)
    case bool(Bool)
    case string(String)
    case set(Set<TLAValue>)
    case tuple([TLAValue])
    case record(TLARecord)
    case function([TLAValue: TLAValue])
    case constant(String)

    @_documentation(visibility: internal)
    public static func canonicalSwiftString(_ value: String) -> Self {
        .string(value.precomposedStringWithCanonicalMapping)
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        switch (lhs, rhs) {
        case (.int(let a), .int(let b)): a == b
        case (.bool(let a), .bool(let b)): a == b
        case (.string(let a), .string(let b)), (.constant(let a), .constant(let b)):
            FormalStringIdentity.equal(a, b)
        case (.set(let a), .set(let b)): a == b
        case (.tuple(let a), .tuple(let b)): a == b
        case (.record(let a), .record(let b)): a == b
        case (.function(let a), .function(let b)): a == b
        default: false
        }
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(orderingKind)
        switch self {
        case .int(let value): hasher.combine(value)
        case .bool(let value): hasher.combine(value)
        case .string(let value), .constant(let value): FormalStringIdentity.hash(value, into: &hasher)
        case .set(let values): hasher.combine(values)
        case .tuple(let values): hasher.combine(values)
        case .record(let value): hasher.combine(value)
        case .function(let value): hasher.combine(value)
        }
    }

    public var description: String { _tlaForm().spelling }

    /// Literal syntax using the value's names as supplied. The caller resolves model-value symbols before rendering.
    var expressionSyntax: TLAPlusSyntax.ExprSyntax? { _tlaForm().syntax }

    private enum RenderedForm {
        case expression(ExprSyntax)
        case text(String)

        var syntax: ExprSyntax? {
            guard case .expression(let syntax) = self else { return nil }
            return syntax
        }

        var spelling: String {
            switch self {
            case .expression(let syntax): syntax.description
            case .text(let spelling): spelling
            }
        }

        func containsBinderSpelling(_ name: String) -> Bool {
            switch self {
            case .expression(let syntax):
                // Constructed tokens are separated by punctuation or whitespace wherever a binder name could occur.
                return syntax.tokens().contains { $0.text.contains(name) }
            case .text(let spelling): return spelling.contains(name)
            }
        }
    }

    package var isTLCConfigurationLiteral: Bool {
        switch self {
        // CFG values require a numeric token; larger integers render as expressions.
        case .int(let value): value >= 0 && value <= 1_000_000_000
        case .bool, .constant: true
        case .string(let value):
            !value.unicodeScalars.contains { $0 == "\"" || $0 == "\\" || $0.value < 32 }
        case .set(let values): values.allSatisfy(\.isTLCConfigurationLiteral)
        case .tuple, .record, .function: false
        }
    }

    private func _tlaForm(_ depth: Int = 0) -> RenderedForm {
        switch self {
        case .int(let n): return Self._integerForm(n)
        case .bool(let b): return .expression(.boolean(b))
        case .string(let value):
            var literal = "\""
            for scalar in FormalStringEncoding.encode(value).unicodeScalars {
                switch scalar {
                case "\"": literal += "\\\""
                case "\\": literal += "\\\\"
                case "\n": literal += "\\n"
                case "\r": literal += "\\r"
                case "\t": literal += "\\t"
                case "\u{c}": literal += "\\f"
                default: literal.unicodeScalars.append(scalar)
                }
            }
            return .text(literal + "\"")
        case .set(let values):
            return Self._setForm(values, depth: depth)
        case .tuple(let values):
            let members = values.map { $0._tlaForm(depth) }
            let elements = members.compactMap(\.syntax)
            if elements.count == members.count { return .expression(.tuple(elements)) }
            return .text("<<\(members.map(\.spelling).joined(separator: ", "))>>")
        case .record(let record): return Self._recordForm(record, depth: depth)
        case .function(let mapping): return Self._functionForm(mapping, depth: depth)
        case .constant(let name):
            if isTLADeclarationName(name), let identifier = try? IdentifierSyntax(validating: name) {
                return .expression(.reference(identifier))
            }
            return .text(name)
        }
    }

    private static func _setForm(_ values: Set<Self>, depth: Int) -> RenderedForm {
        let members = values.map { $0._tlaForm(depth) }
        let elements = members.compactMap(\.syntax)
        guard elements.count == members.count else {
            return .text("{\(members.map(\.spelling).sorted().joined(separator: ", "))}")
        }
        // Compare the ASCII spelling, including separators and trivia, without flattening the syntax into text.
        let keyed = elements.map { syntax in
            (syntax: syntax, chunks: syntax.tokens().flatMap { [$0.leadingTrivia, $0.spelling] })
        }
        let sorted = keyed.sorted { $0.chunks.joined().lexicographicallyPrecedes($1.chunks.joined()) }
        return .expression(SetEnumerationExprSyntax(elements: sorted.map(\.syntax)).expression)
    }

    private static func _recordForm(_ record: TLARecord, depth: Int) -> RenderedForm {
        let literalNames = !record.fields.isEmpty && record.fields.allSatisfy { isTLARecordFieldName($0.name) }
        if !literalNames {
            let entries = record.fields.map { (Self.string($0.name), $0.value) }
            // Preserve duplicate-key payloads until their value contract is resolved.
            if Set(entries.map { $0.0 }).count == entries.count {
                return _functionForm(Dictionary(uniqueKeysWithValues: entries), depth: depth)
            }
        }
        let fields = record.fields.map { (name: $0.name, form: $0.value._tlaForm(depth)) }
        if literalNames, Set(fields.map(\.name)).count == fields.count {
            let typedFields = fields.compactMap { field -> (IdentifierSyntax, ExprSyntax)? in
                guard let identifier = try? IdentifierSyntax(validating: field.name),
                      let value = field.form.syntax else { return nil }
                return (identifier, value)
            }
            if typedFields.count == fields.count, let syntax = try? RecordExprSyntax(.literal, fields: typedFields) {
                return .expression(syntax.expression)
            }
        }
        let rendered = fields.map { "\($0.name) |-> \($0.form.spelling)" }
        return .text("[\(rendered.joined(separator: ", "))]")
    }

    private static func _functionForm(_ mapping: [Self: Self], depth: Int) -> RenderedForm {
        let entries = mapping.sorted { $0.key < $1.key }.map {
            (key: $0.key._tlaForm(depth + 1), value: $0.value._tlaForm(depth + 1))
        }
        var name = "__tla_fn_\(depth)"
        while entries.contains(where: { $0.key.containsBinderSpelling(name) || $0.value.containsBinderSpelling(name) }) { name += "_" }
        let constantValue = Set(mapping.values).count == 1
        if let syntax = _functionSyntax(entries, binder: name, constantValue: constantValue) {
            return .expression(syntax)
        }
        let rendered = entries.map { (key: $0.key.spelling, value: $0.value.spelling) }
        let domain = "{\(rendered.map(\.key).joined(separator: ", "))}"
        if rendered.isEmpty { return .text("[\(name) \\in \(domain) |-> TRUE]") }
        if constantValue { return .text("[\(name) \\in \(domain) |-> \(rendered[0].value)]") }
        let body = rendered.map { "(\(name) = \($0.key)) -> \($0.value)" }.joined(separator: " [] ")
        return .text("[\(name) \\in \(domain) |-> CASE \(body)]")
    }

    private static func _functionSyntax(
        _ entries: [(key: RenderedForm, value: RenderedForm)], binder name: String, constantValue: Bool
    ) -> ExprSyntax? {
        guard let binder = try? IdentifierSyntax(validating: name) else { return nil }
        let keys = entries.compactMap(\.key.syntax)
        guard keys.count == entries.count else { return nil }
        let body: ExprSyntax
        if entries.isEmpty {
            body = .boolean(true)
        } else if constantValue {
            guard let value = entries[0].value.syntax else { return nil }
            body = value
        } else {
            let variable = ExprSyntax.reference(binder)
            var arms: [CaseArmSyntax] = []
            for (key, entry) in zip(keys, entries) {
                // The binary builder groups prefix operands, changing the legacy negative-key spelling.
                guard key.expressionKind != .prefix(.negative), let value = entry.value.syntax else { return nil }
                arms.append(.init(condition: .parentheses(.equal(variable, key)), value: value))
            }
            guard let cases = try? CaseExprSyntax(arms: arms) else { return nil }
            body = cases.expression
        }
        let domain = SetEnumerationExprSyntax(elements: keys).expression
        return (try? FunctionConstructorExprSyntax(name: binder, domain: domain, body: body))?.expression
    }

    private static func _integerForm(_ value: Int) -> RenderedForm {
        // TLC parses only 32-bit natural literals; split larger values into small operands.
        let radix = 1_000_000_000
        if (-radix...radix).contains(value) {
            let literal = ExprSyntax.integer(value.magnitude)
            return .expression(value < 0 ? PrefixOperatorExprSyntax(operator: .negative, operand: literal).expression : literal)
        }
        let quotient = _integerForm(value / radix)
        let remainder = value % radix
        if value > 0, let factor = quotient.syntax {
            let product = ExprSyntax.binary(factor, .multiply, .integer(UInt(radix)))
            return .expression(.parentheses(.add(product, .integer(remainder.magnitude))))
        }
        // The large-negative spelling relies on SANY's grouping of unary minus and multiplication.
        return .text("(\(quotient.spelling) * \(radix) \(remainder < 0 ? "-" : "+") \(remainder.magnitude))")
    }
}

public enum TLAValueCodingError: Error, Sendable, Equatable {
    case unsupportedVersion(Int)
    case unknownTag(String)
    case malformedValue(String)
}

extension TLAValue: Codable {
    private enum CodingKeys: String, CodingKey, CaseIterable {
        case version
        case tag
        case value
        case elements
        case fields
        case mappings
    }

    private enum Tag: String {
        case int
        case bool
        case string
        case set
        case tuple
        case record
        case function
        case constant
    }

    private struct DynamicCodingKey: CodingKey, Hashable {
        let stringValue: String
        let intValue: Int?

        init?(stringValue: String) {
            self.stringValue = stringValue
            intValue = nil
        }

        init?(intValue: Int) {
            stringValue = String(intValue)
            self.intValue = intValue
        }
    }

    private struct RecordEntry: Codable {
        let key: String
        let value: TLAValue
    }

    private struct FunctionEntry: Codable {
        let key: TLAValue
        let value: TLAValue
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard container.contains(.version), container.contains(.tag) else {
            throw TLAValueCodingError.malformedValue("value")
        }
        guard let version = try? container.decode(Int.self, forKey: .version) else {
            throw TLAValueCodingError.malformedValue("value")
        }
        guard version == 1 else {
            throw TLAValueCodingError.unsupportedVersion(version)
        }
        guard let tagName = try? container.decode(String.self, forKey: .tag), let tag = Tag(rawValue: tagName) else {
            let tagName = (try? container.decode(String.self, forKey: .tag)) ?? ""
            throw TLAValueCodingError.unknownTag(tagName)
        }

        switch tag {
        case .int:
            try Self.requireKeys([.version, .tag, .value], from: decoder, for: tag)
            guard let value = try? container.decode(Int.self, forKey: .value) else {
                throw TLAValueCodingError.malformedValue(tag.rawValue)
            }
            self = .int(value)
        case .bool:
            try Self.requireKeys([.version, .tag, .value], from: decoder, for: tag)
            guard let value = try? container.decode(Bool.self, forKey: .value) else {
                throw TLAValueCodingError.malformedValue(tag.rawValue)
            }
            self = .bool(value)
        case .string:
            try Self.requireKeys([.version, .tag, .value], from: decoder, for: tag)
            guard let value = try? container.decode(String.self, forKey: .value) else {
                throw TLAValueCodingError.malformedValue(tag.rawValue)
            }
            self = .string(value)
        case .constant:
            try Self.requireKeys([.version, .tag, .value], from: decoder, for: tag)
            guard let value = try? container.decode(String.self, forKey: .value) else {
                throw TLAValueCodingError.malformedValue(tag.rawValue)
            }
            self = .constant(value)
        case .set:
            try Self.requireKeys([.version, .tag, .elements], from: decoder, for: tag)
            guard let elements = try? container.decode([TLAValue].self, forKey: .elements),
                  Set(elements).count == elements.count else {
                throw TLAValueCodingError.malformedValue(tag.rawValue)
            }
            self = .set(Set(elements))
        case .tuple:
            try Self.requireKeys([.version, .tag, .elements], from: decoder, for: tag)
            guard let elements = try? container.decode([TLAValue].self, forKey: .elements) else {
                throw TLAValueCodingError.malformedValue(tag.rawValue)
            }
            self = .tuple(elements)
        case .record:
            try Self.requireKeys([.version, .tag, .fields], from: decoder, for: tag)
            guard let fields = try? container.decode([RecordEntry].self, forKey: .fields),
                  Set(fields.map { TLAValue.string($0.key) }).count == fields.count else {
                throw TLAValueCodingError.malformedValue(tag.rawValue)
            }
            self = .record(TLARecord(fields.map { .init($0.key, $0.value) }))
        case .function:
            try Self.requireKeys([.version, .tag, .mappings], from: decoder, for: tag)
            guard let mappings = try? container.decode([FunctionEntry].self, forKey: .mappings),
                  Set(mappings.map(\.key)).count == mappings.count else {
                throw TLAValueCodingError.malformedValue(tag.rawValue)
            }
            self = .function(Dictionary(uniqueKeysWithValues: mappings.map { ($0.key, $0.value) }))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(1, forKey: .version)

        switch self {
        case .int(let value):
            try container.encode(Tag.int.rawValue, forKey: .tag)
            try container.encode(value, forKey: .value)
        case .bool(let value):
            try container.encode(Tag.bool.rawValue, forKey: .tag)
            try container.encode(value, forKey: .value)
        case .string(let value):
            try container.encode(Tag.string.rawValue, forKey: .tag)
            try container.encode(value, forKey: .value)
        case .set(let elements):
            try container.encode(Tag.set.rawValue, forKey: .tag)
            try container.encode(Array(elements), forKey: .elements)
        case .tuple(let elements):
            try container.encode(Tag.tuple.rawValue, forKey: .tag)
            try container.encode(elements, forKey: .elements)
        case .record(let fields):
            try container.encode(Tag.record.rawValue, forKey: .tag)
            try container.encode(fields.fields.map { RecordEntry(key: $0.name, value: $0.value) }, forKey: .fields)
        case .function(let mappings):
            try container.encode(Tag.function.rawValue, forKey: .tag)
            try container.encode(mappings.map { FunctionEntry(key: $0.key, value: $0.value) }, forKey: .mappings)
        case .constant(let value):
            try container.encode(Tag.constant.rawValue, forKey: .tag)
            try container.encode(value, forKey: .value)
        }
    }

    private static func requireKeys(_ expected: Set<CodingKeys>, from decoder: Decoder, for tag: Tag) throws {
        let container = try decoder.container(keyedBy: DynamicCodingKey.self)
        guard Set(container.allKeys.map(\.stringValue)) == Set(expected.map(\.rawValue)) else {
            throw TLAValueCodingError.malformedValue(tag.rawValue)
        }
    }
}

extension TLAValue: ExpressibleByIntegerLiteral {
    public init(integerLiteral value: Int) { self = .int(value) }
}

extension TLAValue: ExpressibleByBooleanLiteral {
    public init(booleanLiteral value: Bool) { self = .bool(value) }
}

extension TLAValue: Comparable {
    public static func < (lhs: TLAValue, rhs: TLAValue) -> Bool {
        guard lhs.orderingKind == rhs.orderingKind else {
            return lhs.orderingKind < rhs.orderingKind
        }

        switch (lhs, rhs) {
        case (.int(let a), .int(let b)): return a < b
        case (.bool(let a), .bool(let b)): return (a ? 1 : 0) < (b ? 1 : 0)
        case (.string(let a), .string(let b)): return FormalStringIdentity.less(a, b)
        case (.set(let a), .set(let b)):
            return a.sorted().lexicographicallyPrecedes(b.sorted())
        case (.tuple(let a), .tuple(let b)):
            return a.lexicographicallyPrecedes(b)
        case (.record(let a), .record(let b)):
            return recordFields(a.fields, precede: b.fields)
        case (.function(let a), .function(let b)):
            return functionEntries(a, precede: b)
        case (.constant(let a), .constant(let b)): return FormalStringIdentity.less(a, b)
        default: return false
        }
    }

    private var orderingKind: Int {
        switch self {
        case .int: 0
        case .bool: 1
        case .string: 2
        case .set: 3
        case .tuple: 4
        case .record: 5
        case .function: 6
        case .constant: 7
        }
    }

    private static func recordFields(
        _ lhs: [TLARecord.Field],
        precede rhs: [TLARecord.Field]
    ) -> Bool {
        for (left, right) in zip(lhs, rhs) {
            if FormalStringIdentity.equal(left.name, right.name) == false {
                return FormalStringIdentity.less(left.name, right.name)
            }
            if (left.value == right.value) == false { return left.value < right.value }
        }
        return lhs.count < rhs.count
    }

    private static func functionEntries(
        _ lhs: [TLAValue: TLAValue],
        precede rhs: [TLAValue: TLAValue]
    ) -> Bool {
        let leftKeys = lhs.keys.sorted()
        let rightKeys = rhs.keys.sorted()
        for (leftKey, rightKey) in zip(leftKeys, rightKeys) {
            if (leftKey == rightKey) == false { return leftKey < rightKey }
            guard let leftValue = lhs[leftKey], let rightValue = rhs[rightKey] else {
                return leftKeys.count < rightKeys.count
            }
            if (leftValue == rightValue) == false { return leftValue < rightValue }
        }
        return leftKeys.count < rightKeys.count
    }

}

extension TLAValue: ExpressibleByStringLiteral {
    public init(stringLiteral value: String) { self = .string(value) }
}
