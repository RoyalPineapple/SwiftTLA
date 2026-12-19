import Foundation
import SwiftTLA

extension CompiledValue {
    package func rendered(using layout: DeclTable) throws -> TLAValue {
        switch self {
        case .integer(let value):
            return .int(value)
        case .boolean(let value):
            return .bool(value)
        case .string(let value):
            return .string(value)
        case .controlLocation(let id):
            guard let label = layout.controlLocation(id) else {
                throw CompiledEvaluationError.invalidControlLocationID(id)
            }
            return .string(label.formalName)
        case .set(let values):
            return .set(try Set(values.map { try $0.rendered(using: layout) }))
        case .tuple(let values):
            return .tuple(try values.map { try $0.rendered(using: layout) })
        case .record(let values):
            return .record(TLARecord(try values.fields.map { field in
                guard case .string(let name) = try field.key.rendered(using: layout) else {
                    throw CompiledEvaluationError.invalidRecordKey(field.key)
                }
                return .init(name, try field.value.rendered(using: layout))
            }))
        case .function(let values):
            return .function(try values.reduce(into: [TLAValue: TLAValue]()) { renderedMapping, entry in
                renderedMapping[try entry.key.rendered(using: layout)] = try entry.value.rendered(using: layout)
            })
        case .constant(let value):
            return .constant(value)
        }
    }
}
