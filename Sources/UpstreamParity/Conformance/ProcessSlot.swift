import Foundation
import SwiftTLA
import SwiftTLACheckedModel
import SwiftTLAExport

/// A saved step result is optional in the checked model. The generated machine
/// stores it as an empty or singleton sequence. A loop index is an integer in both.
struct ProcessSlot: Equatable, Sendable {
    let native: String
    let missing: TLAValue?
    let encodedMissing: Data?
    private let marker: String?

    /// TLC JSON erases the distinction between a model value and a string
    /// with the same spelling. Match both candidates and demand a unique state.
    struct AmbiguousNil: Sendable, Equatable {
        let present: CanonicalValue
    }
    private let ambiguous: AmbiguousNil?

    init(_ local: CheckedModel.Process.Plan.Local, names: ExportedNames) throws {
        native = local.storageName
        guard local.start == nil else {
            missing = nil
            encodedMissing = nil
            marker = nil
            ambiguous = nil
            return
        }
        let string = ModelType.optional(local.type).usesStringNil
        let absent = string ? "none" : names.none.text
        let sentinel: TLAValue = string ? .string(absent) : .constant(absent)
        marker = absent
        let other: TLAValue = string ? .constant(absent) : .string(absent)
        switch local.type {
        case .string: ambiguous = .init(present: .string(absent))
        case .enumeration(let family) where !family.tagged && !family.isUnion && family.cases.contains(where: { $0.formalValue == other }):
            ambiguous = .init(present: try CanonicalValue(other))
        default: ambiguous = nil
        }
        missing = sentinel
        var writer = CanonicalWriter()
        try writer.value(sentinel)
        encodedMissing = Data(writer.bytes)
    }

    func trace(_ value: Any, family: Bool, at index: Int) throws -> Any {
        guard let marker else { return value }
        func map(_ member: Any) -> Any {
            guard let text = member as? String, text.utf8.elementsEqual(marker.utf8) else { return [member] }
            if let ambiguous { return ambiguous }
            return [Any]()
        }
        if !family { return map(value) }
        if let values = value as? [Any] { return values.map(map) }
        if let entries = value as? [String: Any] { return entries.mapValues(map) }
        throw TLCTraceError.invalidState(index)
    }

    func restore(_ value: TLAValue, family: Bool) throws -> TLAValue {
        guard let missing else { return value }
        let error = EvidenceFormatError.invalidField(record: native, field: "saved process value")
        func map(_ member: TLAValue) throws -> TLAValue {
            guard case .tuple(let values) = member, values.count <= 1, values.first != missing else { throw error }
            return values.first ?? missing
        }
        if !family { return try map(value) }
        guard case .function(let values) = value else { throw error }
        return .function(try values.mapValues(map))
    }
}
