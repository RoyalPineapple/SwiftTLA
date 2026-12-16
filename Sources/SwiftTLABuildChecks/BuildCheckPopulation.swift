import Foundation
import SwiftTLA

enum BuildCheckPopulation {
    static func digest<Machine: StateMachine>(starts: [Machine]) throws -> String {
        try digest(starts.map { try $0.formalProjection(of: $0.snapshot) })
    }

    static func digest(_ projections: [TLAStateProjection]) throws -> String {
        let rows = projections.map { $0.entries.map { Field($0.token.description, $0.value) } }
        return BuildCheckDigest.sha256(try BuildCheckDigest.encode(rows))
    }

    private struct Field: Encodable {
        let name: Data
        let value: Value

        init(_ name: String, _ value: TLAValue) {
            self.name = Data(name.utf8)
            self.value = Value(contents: value)
        }
    }

    private struct Pair: Encodable {
        let key: Value
        let value: Value
    }

    private struct Value: Encodable {
        let contents: TLAValue

        func encode(to encoder: any Encoder) throws {
            var list = encoder.unkeyedContainer()
            switch contents {
            case .int(let value):
                try list.encode("integer")
                try list.encode(value)
            case .bool(let value):
                try list.encode("boolean")
                try list.encode(value)
            case .string(let value):
                try list.encode("string")
                try list.encode(Data(value.utf8))
            case .constant(let value):
                try list.encode("constant")
                try list.encode(Data(value.utf8))
            case .tuple(let values):
                try list.encode("tuple")
                try list.encode(values.map(Value.init(contents:)))
            case .set(let values):
                try list.encode("set")
                try list.encode(values.sorted().map(Value.init(contents:)))
            case .record(let record):
                try list.encode("record")
                try list.encode(record.fields.map { Field($0.name, $0.value) })
            case .function(let values):
                try list.encode("function")
                try list.encode(values.sorted { $0.key < $1.key }.map {
                    Pair(key: Value(contents: $0.key), value: Value(contents: $0.value))
                })
            }
        }
    }
}
