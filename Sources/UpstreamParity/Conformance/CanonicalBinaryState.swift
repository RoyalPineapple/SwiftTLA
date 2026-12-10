import Foundation
import SwiftTLA

/// Versioned, complete value identity for parity evidence. This is a wire
/// contract between independent producers, not a model execution API.
enum CanonicalBinaryState {
    private static let fullVersion = Data("STLASV01".utf8)
    private static let viewVersion = Data("STLAVW01".utf8)

    static func isView<Bytes: Collection>(_ data: Bytes) -> Bool where Bytes.Element == UInt8 {
        data.starts(with: viewVersion)
    }

    enum CodingError: Error {
        case lengthOverflow
        case malformed
        case duplicateFunctionKey
    }

    /// Reuses its buffers: each `encode` replaces `bytes`.
    struct Encoder {
        private var out = CanonicalWriter()
        private var fields = TypedFields()
        private var ranges: [Range<Int>] = []

        var bytes: [UInt8] { out.bytes }

        mutating func encode(_ projection: TLAStateProjection, viewed: Bool = false) throws {
            out.reset()
            ranges.removeAll(keepingCapacity: true)
            out.bytes.append(contentsOf: viewed ? viewVersion : fullVersion)
            let entries = projection.entries
            if viewed, entries.count != 1 || entries.first?.token.description != "View" {
                throw CodingError.malformed
            }
            try out.count(entries.count)
            for entry in entries {
                try out.string(entry.token.description)
                let start = out.bytes.count
                try out.value(entry.value)
                ranges.append(start..<out.bytes.count)
            }
        }

        /// The two wire records share values, but carry different headers and field orders.
        mutating func encode(_ full: TLAStateProjection, tupleView positions: [Int],
                             key: inout Encoder) throws {
            try encode(full)
            try encodeView(positions, key: &key)
        }

        mutating func encode(tupleView positions: [Int], key: inout Encoder,
                             visit: (inout TypedFields) throws -> Bool,
                             projection: () throws -> TLAStateProjection) throws {
            do {
                if try encodeFields(visit) {
                    try encodeView(positions, key: &key)
                    return
                }
            } catch is TLAStateProjectionDiagnostic {
                // Materialization preserves source-order diagnostics, including nested paths.
            } catch is CodingError {
                // Distinct formal values can share canonical bytes. Resolve them through the projection.
            }
            try encode(projection(), tupleView: positions, key: &key)
        }

        /// The complete state from the generated field walk, with the same fallbacks as a tuple VIEW.
        mutating func encode(visit: (inout TypedFields) throws -> Bool,
                             projection: () throws -> TLAStateProjection) throws {
            do {
                if try encodeFields(visit) { return }
            } catch is TLAStateProjectionDiagnostic {
                // Materialization preserves source-order diagnostics, including nested paths.
            } catch is CodingError {
                // Distinct formal values can share canonical bytes. Resolve them through the projection.
            }
            try encode(projection())
        }

        private mutating func encodeFields(_ visit: (inout TypedFields) throws -> Bool) throws -> Bool {
            fields.reset()
            guard try visit(&fields) else { return false }
            fields.entries.sort { $0.0.description.utf8.lexicographicallyPrecedes($1.0.description.utf8) }
            let entries = fields.entries
            out.reset()
            ranges.removeAll(keepingCapacity: true)
            out.bytes.append(contentsOf: fullVersion)
            try out.count(entries.count)
            for (index, entry) in entries.enumerated() {
                guard index == 0 || entry.0 != entries[index - 1].0 else { throw CodingError.malformed }
                try out.string(entry.0.description)
                let start = out.bytes.count
                out.bytes.append(contentsOf: fields.out.bytes[entry.1])
                ranges.append(start..<out.bytes.count)
            }
            return true
        }

        private func encodeView(_ positions: [Int], key: inout Encoder) throws {
            key.out.reset()
            key.out.bytes.append(contentsOf: viewVersion)
            try key.out.count(1)
            try key.out.string("View")
            let tuple = key.out.begin(6)
            try key.out.count(positions.count)
            for position in positions {
                guard ranges.indices.contains(position) else { throw CodingError.malformed }
                key.out.bytes.append(contentsOf: out.bytes[ranges[position]])
            }
            try key.out.finish(tuple)
        }
    }

    struct TypedFields: _NativeProjectionSink {
        fileprivate var entries: [(TLAStateProjection.Token, Range<Int>)] = []
        fileprivate var out = CanonicalWriter()

        fileprivate mutating func reset() {
            entries.removeAll(keepingCapacity: true)
            out.reset()
        }

        mutating func field<T>(_ token: TLAStateProjection.Token, _ value: T, _ write: (T, inout Self) throws -> Void) throws {
            let start = out.bytes.count
            try write(value, &self)
            entries.append((token, start..<out.bytes.count))
        }

        mutating func projected(_ value: TLAValue) throws {
            try TLAStateProjection.validate(value, at: "")
            try out.value(value)
        }

        mutating func record(_ layout: _NativeProjectionRecord, _ field: (Int, inout Self) throws -> Void) throws {
            guard let order = layout.canonicalOrder else { throw CodingError.malformed }
            let record = out.begin(order.isEmpty ? 6 : 7)
            try out.count(order.count)
            for index in order {
                try out.string(layout.names[index])
                try field(index, &self)
            }
            try out.finish(record)
        }

        mutating func members<C: Collection & Sendable>(_ members: C, _ write: (C.Element, inout Self) throws -> Void) throws where C.Element: Sendable {
            let set = out.begin(5)
            try out.count(members.count)
            let mark = out.mark
            for member in members {
                let start = out.bytes.count
                try write(member, &self)
                out.push(key: start..<out.bytes.count)
            }
            _ = try out.sort(since: mark, duplicate: .malformed)
            try out.finish(set)
        }

        mutating func constantFunction<S: Sequence, K, V>(_ entries: S, key: (K) throws -> TLAValue,
            value: (V, inout Self) throws -> Void) throws where S.Element == (key: K, value: V) {
            let function = out.begin(8)
            let countOffset = out.bytes.count
            try out.count(0)
            let mark = out.mark
            for entry in entries {
                let index = try key(entry.key)
                guard case .constant(let name) = index, TLAStateProjection.Token(validating: name) != nil else {
                    throw CodingError.malformed
                }
                let start = out.bytes.count
                try out.value(index)
                let keyEnd = out.bytes.count
                try value(entry.value, &self)
                out.push(key: start..<keyEnd, extent: start..<out.bytes.count)
            }
            let written = try out.sort(since: mark, duplicate: .duplicateFunctionKey)
            // An empty function is the empty tuple.
            if written == 0 { out.bytes[function - 1] = 6 }
            try out.patchCount(written, at: countOffset)
            try out.finish(function)
        }
    }

    static func encode(_ projection: TLAStateProjection, viewed: Bool = false) throws -> Data {
        var encoder = Encoder()
        try encoder.encode(projection, viewed: viewed)
        return Data(encoder.bytes)
    }

    static func validate(_ data: Data) throws {
        var cursor = Cursor(data: data)
        let version = try cursor.take(8)
        guard version == fullVersion || version == viewVersion else {
            throw CodingError.malformed
        }
        let count = try cursor.count()
        if version == viewVersion && count != 1 { throw CodingError.malformed }
        guard count <= (data.count - cursor.offset) / 9 else { throw CodingError.malformed }
        var previous: Data?
        for _ in 0..<count {
            let name = try cursor.stringBytes()
            if version == viewVersion && name != Data("View".utf8) { throw CodingError.malformed }
            guard previous.map({ $0.lexicographicallyPrecedes(name) }) ?? true else {
                throw CodingError.malformed
            }
            previous = name
            try cursor.value()
        }
        guard cursor.atEnd else { throw CodingError.malformed }
    }

    /// Re-key the upstream graph without dropping any participant, field, or value.
    static func wrappingIndexedField(in data: Data, layout: PortCatalog.IndexedRecord) throws -> Data {
        var cursor = Cursor(data: data)
        guard try cursor.take(8) == fullVersion else { throw CodingError.malformed }
        let count = try cursor.count()
        var fields: [(String, Data)] = []
        var found = false
        for _ in 0..<count {
            let name = String(decoding: try cursor.stringBytes(), as: UTF8.self)
            if name == layout.field {
                guard try cursor.byte() == 6 else { throw CodingError.malformed }
                let length = try cursor.count()
                let end = cursor.offset + length
                let members = try cursor.count()
                var value = Data()
                var patches: [LengthPatch] = []
                let sequence = beginValue(tag: 6, to: &value)
                try appendCount(members, to: &value)
                for _ in 0..<members {
                    let record = beginValue(tag: 7, to: &value)
                    try appendCount(1, to: &value)
                    try appendString(layout.field, to: &value)
                    value.append(try cursor.encodedValue())
                    try finishValue(lengthOffset: record, in: value, patches: &patches)
                }
                guard cursor.offset == end else { throw CodingError.malformed }
                try finishValue(lengthOffset: sequence, in: value, patches: &patches)
                apply(patches, to: &value)
                fields.append((layout.record, value))
                found = true
            } else {
                guard name != layout.record else { throw CodingError.malformed }
                fields.append((name, try cursor.encodedValue()))
            }
        }
        guard found, cursor.atEnd else { throw CodingError.malformed }
        var result = fullVersion
        try appendCount(count, to: &result)
        for (name, value) in fields.sorted(by: { $0.0.utf8.lexicographicallyPrecedes($1.0.utf8) }) {
            try appendString(name, to: &result)
            result.append(value)
        }
        return result
    }

    /// Compare complete reference states in the port's representation. Every tuple slot becomes
    /// exactly one named field. Preserve sequence order and restore canonical set order.
    static func mappingUpstreamTuples(_ data: Data, layouts: [String: PortCatalog.TupleRecord]) throws -> Data {
        guard !layouts.isEmpty else { return data }
        var cursor = Cursor(data: data)
        guard try cursor.take(8) == fullVersion else { throw CodingError.malformed }
        let count = try cursor.count()
        var output = fullVersion
        try appendCount(count, to: &output)
        var used = 0
        for _ in 0..<count {
            let field = try cursor.stringBytes()
            try appendCount(field.count, to: &output)
            output.append(field)
            if let layout = layouts[String(decoding: field, as: UTF8.self)] {
                try cursor.mapTuple(containers: layout.containers[...], fields: layout.fields, to: &output)
                used += 1
            } else {
                output.append(try cursor.encodedValue())
            }
        }
        guard used == layouts.count, cursor.atEnd else { throw CodingError.malformed }
        return output
    }

    private struct Cursor {
        let data: Data
        var offset = 0
        var atEnd: Bool { offset == data.count }

        mutating func take(_ length: Int) throws -> Data {
            guard length >= 0, length <= data.count - offset else {
                throw CodingError.malformed
            }
            defer { offset += length }
            return data[offset..<(offset + length)]
        }

        mutating func byte() throws -> UInt8 {
            guard offset < data.count else { throw CodingError.malformed }
            defer { offset += 1 }
            return data[offset]
        }

        mutating func count() throws -> Int {
            guard data.count - offset >= 4 else { throw CodingError.malformed }
            let value = (Int(data[offset]) << 24) | (Int(data[offset + 1]) << 16)
                | (Int(data[offset + 2]) << 8) | Int(data[offset + 3])
            offset += 4
            return value
        }

        mutating func stringBytes() throws -> Data {
            let length = try count()
            let bytes = try take(length)
            guard String(data: bytes, encoding: .utf8) != nil else {
                throw CodingError.malformed
            }
            return bytes
        }

        mutating func encodedValue() throws -> Data {
            let start = offset
            try value()
            return data[start..<offset]
        }

        mutating func mapTuple(containers: ArraySlice<PortCatalog.TupleRecord.Container>,
                               fields: [String], to output: inout Data) throws {
            let container = containers.first
            let expected: UInt8 = container == .set ? 5 : 6
            guard try byte() == expected else { throw CodingError.malformed }
            let length = try count()
            guard length <= data.count - offset else { throw CodingError.malformed }
            let end = offset + length
            let members = try count()
            var payload = Data()
            try CanonicalBinaryState.appendCount(members, to: &payload)
            if let container {
                var set = [Data]()
                for _ in 0..<members {
                    if container == .sequence {
                        try mapTuple(containers: containers.dropFirst(), fields: fields, to: &payload)
                    } else {
                        var element = Data()
                        try mapTuple(containers: containers.dropFirst(), fields: fields, to: &element)
                        set.append(element)
                    }
                }
                for value in set.sorted(by: { $0.lexicographicallyPrecedes($1) }) { payload.append(value) }
                output.append(expected)
            } else {
                guard members == fields.count, !fields.isEmpty, fields.allSatisfy({ !$0.isEmpty }), Set(fields).count == fields.count else { throw CodingError.malformed }
                let values = try fields.map { _ in try encodedValue() }
                for i in fields.indices.sorted(by: { fields[$0].utf8.lexicographicallyPrecedes(fields[$1].utf8) }) {
                    try CanonicalBinaryState.appendString(fields[i], to: &payload)
                    payload.append(values[i])
                }
                output.append(7)
            }
            guard offset == end else { throw CodingError.malformed }
            try CanonicalBinaryState.appendCount(payload.count, to: &output)
            output.append(payload)
        }

        mutating func value() throws {
            let start = offset
            let tag = try byte()
            let length = try count()
            guard length <= data.count - offset else { throw CodingError.malformed }
            let end = offset + length
            switch tag {
            case 1:
                guard length == 8 else { throw CodingError.malformed }
                offset += 8
            case 2:
                guard length == 1, try byte() <= 1 else { throw CodingError.malformed }
            case 3, 4:
                guard String(data: try take(length), encoding: .utf8) != nil else {
                    throw CodingError.malformed
                }
            case 5, 6:
                let members = try count()
                guard offset <= end, members <= (end - offset) / 5 else {
                    throw CodingError.malformed
                }
                var previous: Data?
                for _ in 0..<members {
                    let memberStart = offset
                    try value()
                    if tag == 5 {
                        let encoded = data[memberStart..<offset]
                        guard previous.map({ $0.lexicographicallyPrecedes(encoded) }) ?? true else {
                            throw CodingError.malformed
                        }
                        previous = encoded
                    }
                }
            case 7, 8:
                let members = try count()
                guard offset <= end, members > 0,
                      members <= (end - offset) / (tag == 7 ? 9 : 10) else {
                    throw CodingError.malformed
                }
                var previous: Data?
                for _ in 0..<members {
                    let fieldStart = offset
                    let field: Data
                    if tag == 7 {
                        field = try stringBytes()
                    } else {
                        try value()
                        field = data[fieldStart..<offset]
                    }
                    guard previous.map({ $0.lexicographicallyPrecedes(field) }) ?? true else {
                        throw CodingError.malformed
                    }
                    previous = field
                    try value()
                }
            default:
                throw CodingError.malformed
            }
            guard offset == end, offset > start else { throw CodingError.malformed }
        }
    }

    // Helpers for re-keying reference evidence. Canonical values are written by `CanonicalWriter`.
    private static func beginValue(tag: UInt8, to output: inout Data) -> Int {
        output.append(tag)
        let lengthOffset = output.count
        output.append(contentsOf: [0, 0, 0, 0])
        return lengthOffset
    }

    private struct LengthPatch {
        let offset: Int
        let length: UInt32
    }

    private static func finishValue(
        lengthOffset: Int, in output: Data, patches: inout [LengthPatch]
    ) throws {
        guard let length = UInt32(exactly: output.count - lengthOffset - 4) else {
            throw CodingError.lengthOverflow
        }
        patches.append(LengthPatch(offset: lengthOffset, length: length))
    }

    private static func apply(_ patches: [LengthPatch], to output: inout Data) {
        output.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
            for patch in patches {
                for index in 0..<4 {
                    bytes[patch.offset + index] = UInt8(truncatingIfNeeded:
                        patch.length >> (24 - index * 8))
                }
            }
        }
    }

    private static func appendString(_ value: String, to output: inout Data) throws {
        try appendCount(value.utf8.count, to: &output)
        output.append(contentsOf: value.utf8)
    }

    private static func appendCount(_ count: Int, to output: inout Data) throws {
        guard let value = UInt32(exactly: count) else { throw CodingError.lengthOverflow }
        var bigEndian = value.bigEndian
        withUnsafeBytes(of: &bigEndian) { output.append(contentsOf: $0) }
    }
}

/// Writes canonical values in place into one reused buffer. A value's length is written when it
/// closes. Set members and function entries are written in visiting order, then sorted by
/// rewriting their region of the buffer, so no member owns a separate allocation.
struct CanonicalWriter {
    /// A member awaiting its canonical position: the bytes it sorts by, and the bytes it moves.
    private struct Member {
        let key: Range<Int>
        let extent: Range<Int>
    }

    enum Duplicate {
        case merge
        case malformed
        case duplicateFunctionKey
    }

    var bytes: [UInt8] = []
    private var members: [Member] = []
    private var scratch: [UInt8] = []

    mutating func reset() {
        bytes.removeAll(keepingCapacity: true)
        members.removeAll(keepingCapacity: true)
    }

    /// Writes the tag and a length placeholder; returns the placeholder's offset.
    mutating func begin(_ tag: UInt8) -> Int {
        bytes.append(tag)
        let offset = bytes.count
        uint32(0)
        return offset
    }

    mutating func finish(_ lengthOffset: Int) throws {
        guard let length = UInt32(exactly: bytes.count - lengthOffset - 4) else {
            throw CanonicalBinaryState.CodingError.lengthOverflow
        }
        patch(length, at: lengthOffset)
    }

    mutating func count(_ value: Int) throws {
        guard let count = UInt32(exactly: value) else { throw CanonicalBinaryState.CodingError.lengthOverflow }
        uint32(count)
    }

    mutating func patchCount(_ value: Int, at offset: Int) throws {
        guard let count = UInt32(exactly: value) else { throw CanonicalBinaryState.CodingError.lengthOverflow }
        patch(count, at: offset)
    }

    mutating func string(_ value: String) throws {
        try count(value.utf8.count)
        bytes.append(contentsOf: value.utf8)
    }

    var mark: Int { members.count }

    mutating func push(key: Range<Int>) { members.append(Member(key: key, extent: key)) }

    mutating func push(key: Range<Int>, extent: Range<Int>) { members.append(Member(key: key, extent: extent)) }

    /// Members pushed since `mark` are adjacent and end the buffer. Rewrites them in byte order of
    /// their keys and returns how many remain. Equal keys merge or throw.
    mutating func sort(since mark: Int, duplicate: Duplicate) throws -> Int {
        let count = members.count - mark
        guard count > 1 else {
            members.removeSubrange(mark...)
            return count
        }
        let start = members[mark].extent.lowerBound
        var pending = members
        members = []
        defer {
            pending.removeSubrange(mark...)
            members = pending
        }
        bytes.withUnsafeBufferPointer { buffer in
            pending[mark...].sort { buffer[$0.key].lexicographicallyPrecedes(buffer[$1.key]) }
        }
        scratch.removeAll(keepingCapacity: true)
        scratch.append(contentsOf: bytes[start...])
        bytes.removeSubrange(start...)
        var previous: Range<Int>?
        var written = 0
        for member in pending[mark...] {
            let key = (member.key.lowerBound - start)..<(member.key.upperBound - start)
            if let previous, scratch[previous].elementsEqual(scratch[key]) {
                switch duplicate {
                case .merge: continue
                case .malformed: throw CanonicalBinaryState.CodingError.malformed
                case .duplicateFunctionKey: throw CanonicalBinaryState.CodingError.duplicateFunctionKey
                }
            }
            bytes.append(contentsOf: scratch[(member.extent.lowerBound - start)..<(member.extent.upperBound - start)])
            previous = key
            written += 1
        }
        return written
    }

    mutating func value(_ value: TLAValue) throws {
        switch value {
        case .int(let integer):
            let length = begin(1)
            uint64(UInt64(bitPattern: Int64(integer)))
            try finish(length)
        case .bool(let boolean):
            let length = begin(2)
            bytes.append(boolean ? 1 : 0)
            try finish(length)
        case .string(let string):
            let length = begin(3)
            bytes.append(contentsOf: string.utf8)
            try finish(length)
        case .constant(let constant):
            let length = begin(4)
            bytes.append(contentsOf: constant.utf8)
            try finish(length)
        case .set(let elements):
            let length = begin(5)
            let countOffset = bytes.count
            uint32(0)
            let mark = self.mark
            for element in elements {
                let start = bytes.count
                try self.value(element)
                push(key: start..<bytes.count)
            }
            // Distinct formal values can share canonical bytes; the set keeps one.
            let unique = try sort(since: mark, duplicate: .merge)
            try patchCount(unique, at: countOffset)
            try finish(length)
        case .tuple(let elements):
            let length = begin(6)
            try self.count(elements.count)
            for element in elements { try self.value(element) }
            try finish(length)
        case .record(let record):
            guard !record.fields.isEmpty else { return try emptyTuple() }
            let length = begin(7)
            try count(record.fields.count)
            for field in record.fields {
                try string(field.name)
                try self.value(field.value)
            }
            try finish(length)
        case .function(let mapping):
            try function(mapping)
        }
    }

    private mutating func emptyTuple() throws {
        let length = begin(6)
        uint32(0)
        try finish(length)
    }

    /// A function on 1..n is a tuple; one on strings is a record in UTF-8 field order.
    private mutating func function(_ mapping: [TLAValue: TLAValue]) throws {
        guard !mapping.isEmpty else { return try emptyTuple() }
        if mapping.keys.allSatisfy({ if case .int(let index) = $0 { 1...mapping.count ~= index } else { false } }) {
            // n distinct keys in 1...n are exactly 1...n.
            let length = begin(6)
            try count(mapping.count)
            for index in 1...mapping.count {
                guard let element = mapping[.int(index)] else { throw CanonicalBinaryState.CodingError.malformed }
                try value(element)
            }
            try finish(length)
            return
        }
        if mapping.keys.allSatisfy({ if case .string = $0 { true } else { false } }) {
            let length = begin(7)
            try count(mapping.count)
            let mark = self.mark
            for (key, element) in mapping {
                guard case .string(let name) = key else { throw CanonicalBinaryState.CodingError.malformed }
                let start = bytes.count
                try string(name)
                try value(element)
                // Field names sort by their UTF-8 bytes, without the length prefix.
                push(key: (start + 4)..<(start + 4 + name.utf8.count), extent: start..<bytes.count)
            }
            _ = try sort(since: mark, duplicate: .malformed)
            try finish(length)
            return
        }
        let length = begin(8)
        try count(mapping.count)
        let mark = self.mark
        for (key, element) in mapping {
            let start = bytes.count
            try value(key)
            let keyEnd = bytes.count
            try value(element)
            push(key: start..<keyEnd, extent: start..<bytes.count)
        }
        _ = try sort(since: mark, duplicate: .duplicateFunctionKey)
        try finish(length)
    }

    private mutating func patch(_ value: UInt32, at offset: Int) {
        bytes[offset] = UInt8(truncatingIfNeeded: value >> 24)
        bytes[offset + 1] = UInt8(truncatingIfNeeded: value >> 16)
        bytes[offset + 2] = UInt8(truncatingIfNeeded: value >> 8)
        bytes[offset + 3] = UInt8(truncatingIfNeeded: value)
    }

    private mutating func uint32(_ value: UInt32) {
        bytes.append(UInt8(truncatingIfNeeded: value >> 24))
        bytes.append(UInt8(truncatingIfNeeded: value >> 16))
        bytes.append(UInt8(truncatingIfNeeded: value >> 8))
        bytes.append(UInt8(truncatingIfNeeded: value))
    }

    private mutating func uint64(_ value: UInt64) {
        uint32(UInt32(truncatingIfNeeded: value >> 32))
        uint32(UInt32(truncatingIfNeeded: value))
    }
}
