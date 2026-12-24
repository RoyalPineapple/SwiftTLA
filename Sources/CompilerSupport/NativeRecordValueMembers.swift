import SwiftTLA

package func nativeRecordValueMembers(fields: [String], access: String) -> String {
    // A key path to a field named `Type` or `Protocol` reads as the metatype, even in backticks; `.self` first names the field.
    func keyPath(_ field: String) -> String { ["Type", "Protocol"].contains(field) ? "\\Self.self.`\(field)`" : "\\Self.`\(field)`" }
    let defaults = fields.map { "\($0): Self._formalRecordDefault(for: \(keyPath($0)))" }.joined(separator: ", ")
    let shapes = fields.map { ".init(name: \(String(reflecting: $0)), shape: Self._formalRecordShape(for: \(keyPath($0))))" }.joined(separator: ", ")
    let values = fields.map { ".init(\(String(reflecting: $0)), self.`\($0)`.tlaValue)" }.joined(separator: ", ")
    let formalOrder = fields.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
    // Record field names use exact spelling, in the same order as TLARecord.
    let names = ["record.fields.count == \(fields.count)"] + formalOrder.enumerated().map {
        "record.fields[\($0.offset)].name.utf8.elementsEqual(\(String(reflecting: $0.element)).utf8)"
    }
    let decoded = fields.enumerated().map { index, field in
        "let raw\(index) = record.value(named: \(String(reflecting: field))), "
            + "let value\(index) = Self._formalRecordValue(raw\(index), for: \(keyPath(field)))"
    }
    let guards = (["case .record(let record) = formalValue"] + names + decoded).joined(separator: ",\n")
    let arguments = fields.enumerated().map { "\($0.element): value\($0.offset)" }.joined(separator: ", ")
    let fieldNames = fields.map {
        "if keyPath == \(keyPath($0)) { return \(String(reflecting: $0)) }"
    }.joined(separator: "\n")
    // Formal identity field by field, through each field type's own formal identity.
    let equalities = fields.map { "SwiftTLA._formalValuesEqual(lhs.`\($0)`, rhs.`\($0)`)" }
    // The field names are fixed, so their word is computed here, by the same function the formal
    // value's hash uses at run time, and emitted as a literal.
    let namesWord = "0x" + String(SwiftTLA._FormalHash.recordNamesWord(formalOrder), radix: 16)
    let hashes = ["SwiftTLA._FormalHash.record(namesWord: \(namesWord), into: &hasher)"] + formalOrder.map {
        "SwiftTLA._combineFormalHash(value.`\($0)`, into: &hasher)"
    }
    return """
    \(access)static func _formallyEqual(_ lhs: Self, _ rhs: Self) -> SwiftTLA.TLAValue.BooleanLiteralType {
        \(equalities.isEmpty ? "true" : equalities.joined(separator: " && "))
    }
    \(access)static func _formalHash(_ value: Self, into hasher: inout SwiftTLA._NativeMachineOperations.StateHasher) {
        \(hashes.joined(separator: "\n"))
    }
    \(access)static func equal(_ lhs: Self, _ rhs: Self) -> SwiftTLA.TLAValue.BooleanLiteralType { _formallyEqual(lhs, rhs) }
    \(access)static func hash(_ value: Self, into hasher: inout SwiftTLA._NativeMachineOperations.StateHasher) { _formalHash(value, into: &hasher) }
    \(access)static var _formalKind: SwiftTLA._FormalKind { .record(namesWord: \(namesWord)) }
    \(access)static func _formalRecordFieldName(_ keyPath: PartialKeyPath<Self>) -> String? {
        \(fieldNames)
        return nil
    }
    \(access)static var defaultValue: Self { Self(\(defaults)) }
    \(access)static var formalValueShape: SwiftTLA.FormalValueShape { .record([\(shapes)]) }
    \(access)var tlaValue: SwiftTLA.TLAValue { .record(SwiftTLA.TLARecord([\(values)])) }
    \(access)init?(formalValue: SwiftTLA.TLAValue) {
        guard \(guards) else { return nil }
        self.init(\(arguments))
    }
    """
}
