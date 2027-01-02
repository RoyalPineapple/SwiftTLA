import SwiftTLA
import enum SwiftTLACheckedModel.ModelType

/// A type the generated machine holds, as the emitter writes it: its structure from the gate's checked `ModelType`,
/// its Swift spelling from the author's own syntax. It replaces `CompiledValueType` in the emitter (NOTES-types.md).
///
/// Generated code holds the author's values and calls the author's code, so the Swift type of every value is the one
/// the author wrote: a stored property's annotation, a setting's, an action parameter's. Every generated declaration is
/// a member of the model, in the author's own scope, so that spelling needs no qualification.
///
/// Where the author wrote no type (a property whose type Swift infers, a part of a typealias), the structure spells it
/// with Swift's own types. `FormalString`, `FormalSet`, `FormalDictionary` and `ZeroBasedSequence` have the structure
/// of `String`, `Set` and `Dictionary`: only the author's spelling tells them apart.
struct EmitterType: Hashable {
    let model: ModelType
    let swift: String

    init(_ model: ModelType, authored: String?) {
        self.model = model
        swift = authored ?? Self.spelling(of: model)
    }

    /// The Swift type of a value of `type` written with Swift's and SwiftTLA's own types, and the model's by name.
    static func spelling(of type: ModelType) -> String {
        switch type {
        case .bool: return "Swift.Bool"
        case .int: return "Swift.Int"
        case .string: return "Swift.String"
        case .range(.closed): return "Swift.ClosedRange<Swift.Int>"
        case .range(.halfOpen): return "Swift.Range<Swift.Int>"
        case .set(let element): return "Swift.Set<\(spelling(of: element))>"
        case .array(let element): return "[\(spelling(of: element))]"
        case .optional(let wrapped): return "Swift.Optional<\(spelling(of: wrapped))>"
        case .enumeration(let declared) where declared.isUnion:
            let alternatives = declared.cases.compactMap { $0.fields.first.map { spelling(of: $0.type) } }
            return "SwiftTLA.OneOf<\(alternatives.joined(separator: ", "))>"
        case .enumeration(let declared): return declared.name
        case .recursiveEnum(let name): return name
        case .dictionary(let key, let value): return "[\(spelling(of: key)): \(spelling(of: value))]"
        case .totalMap(let key, let value): return "SwiftTLA.TotalMap<\(spelling(of: key)), \(spelling(of: value))>"
        case .record(let declared) where declared.isTuple:
            return "SwiftTLA.\(declared.name)<\(declared.fields.map { spelling(of: $0.type) }.joined(separator: ", "))>"
        case .record(let declared): return declared.name
        case .identifier(let model): return "SwiftTLA.MemberID<\(model)>"
        case .key(let name): return name
        }
    }
}

extension SwiftEmitter {
    /// The closure `{ value, out in … }` that writes the formal value of an author's value of `type` to a projection sink
    /// (`_NativeProjectionSink`). It reads only the author's value: no conversion to another Swift type comes first.
    ///
    /// A set, sequence, integer-keyed function, tuple or record is walked part by part, as the export writes it. Every
    /// other value writes the formal value its own type gives (`tlaValue`): the author's enum (the conformance its macro
    /// declares), an optional, a string (Unicode NFC for `String`, the exact spelling for `FormalString`), a function on
    /// other keys, a `TotalMap`, a key or a member's id. The parts need no Swift spelling: Swift infers each closure's
    /// parameter from the collection it walks.
    func formalWrite(_ type: ModelType) -> String {
        "{ value, out in\n\(formalVisit(of: "value", type, into: "out", depth: 0))\n}"
    }

    private func formalVisit(of value: String, _ type: ModelType, into out: String, depth: Int) -> String {
        let element = "value\(depth + 1)", child = "out\(depth + 1)"
        func nested(_ part: ModelType) -> String {
            "{ \(element), \(child) in\n\(formalVisit(of: element, part, into: child, depth: depth + 1))\n}"
        }
        func positions(_ fields: [ModelType.Record.Field], read: (String) -> String) -> String {
            fields.enumerated().map { index, field in
                "case \(index): " + formalVisit(of: "\(value).\(read(field.name))", field.type, into: child, depth: depth + 1)
            }.joined(separator: "\n")
        }
        switch type {
        case .bool: return "try \(out).boolean(\(value))"
        case .int: return "try \(out).integer(\(value))"
        case .range: return "try \(out).members(\(value)) { \(element), \(child) in try \(child).integer(\(element)) }"
        case .set(let member): return "try \(out).members(\(value), \(nested(member)))"
        case .array(let member): return "try \(out).sequence(\(value), \(nested(member)))"
        case .dictionary(.int, let item): return "try \(out).integerFunction(\(value), value: \(nested(item)))"
        case .record(let declared) where declared.isTuple:
            return """
            try \(out).tuple(\(declared.fields.count)) { position\(depth), \(child) in
                switch position\(depth) {
                \(positions(declared.fields) { $0 })
                default: throw SwiftTLA.TLAStateProjectionDiagnostic.invalidValue(path: "tuple position")
                }
            }
            """
        case .record(let declared):
            let names = declared.fields.map { String(reflecting: $0.name) }.joined(separator: ", ")
            let layout = sharedConstant("_nativeFormalRecord", type: "SwiftTLA._NativeProjectionRecord",
                value: "SwiftTLA._NativeProjectionRecord([\(names)])")
            return """
            try \(out).record(\(layout)) { ordinal\(depth), \(child) in
                switch ordinal\(depth) {
                \(positions(declared.fields) { "`\($0)`" })
                default: throw SwiftTLA.TLAStateProjectionDiagnostic.invalidValue(path: "record field ordinal")
                }
            }
            """
        case .string, .optional, .enumeration, .recursiveEnum, .dictionary, .totalMap, .identifier, .key:
            return "try \(out).projected(\(value).tlaValue)"
        }
    }
}
