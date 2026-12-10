package func nativeRecordValueMembers(fields: [String], access: String) -> String {
    let defaults = fields.map { "\($0): Self._formalRecordDefault(for: \\Self.`\($0)`)" }.joined(separator: ", ")
    let shapes = fields.map { ".init(name: \(String(reflecting: $0)), shape: Self._formalRecordShape(for: \\Self.`\($0)`))" }.joined(separator: ", ")
    let values = fields.map { ".init(\(String(reflecting: $0)), self.`\($0)`.tlaValue)" }.joined(separator: ", ")
    // The same test as comparing the field-name array with `==`: the count, then each name with Swift `==`.
    let names = ["record.fields.count == \(fields.count)"] + fields.sorted().enumerated().map {
        "record.fields[\($0.offset)].name == \(String(reflecting: $0.element))"
    }
    let decoded = fields.enumerated().map { index, field in
        "let raw\(index) = record.value(named: \(String(reflecting: field))), let value\(index) = Self._formalRecordValue(raw\(index), for: \\Self.`\(field)`)"
    }
    let guards = (["case .record(let record) = formalValue"] + names + decoded).joined(separator: ",\n")
    let arguments = fields.enumerated().map { "\($0.element): value\($0.offset)" }.joined(separator: ", ")
    let fieldNames = fields.map {
        "if keyPath == \\Self.`\($0)` { return \(String(reflecting: $0)) }"
    }.joined(separator: "\n")
    return """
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
