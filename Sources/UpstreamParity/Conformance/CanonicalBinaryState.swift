#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif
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
                if try encodeFields(visit, viewed: false) {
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
            try encode(viewed: false, visit: visit, projection: projection)
        }

        /// An evaluated VIEW from its typed value, with the same fallbacks as a complete state.
        mutating func encode(view value: any _NativeFormalValue,
                             projection: () throws -> TLAStateProjection) throws {
            try encode(viewed: true, visit: { fields in
                guard let token = Self.viewToken else { throw CodingError.malformed }
                try fields.field(token, value) { value, fields in try value._visitFormalValue(into: &fields) }
                return true
            }, projection: projection)
        }

        private static let viewToken = TLAStateProjection.Token(validating: "View")

        private mutating func encode(viewed: Bool, visit: (inout TypedFields) throws -> Bool,
                                     projection: () throws -> TLAStateProjection) throws {
            do {
                if try encodeFields(visit, viewed: viewed) { return }
            } catch is TLAStateProjectionDiagnostic {
                // Materialization preserves source-order diagnostics, including nested paths.
            } catch is CodingError {
                // Distinct formal values can share canonical bytes. Resolve them through the projection.
            }
            try encode(projection(), viewed: viewed)
        }

        /// The walk writes each field's name and value in place after the record header. Generated
        /// walks visit fields in canonical order, so the buffer is already the record; any other
        /// order is sorted by copying.
        private mutating func encodeFields(_ visit: (inout TypedFields) throws -> Bool, viewed: Bool) throws -> Bool {
            let version = viewed ? viewVersion : fullVersion
            try fields.reset(version: version)
            guard try visit(&fields) else { return false }
            let entries = fields.entries
            if viewed, entries.count != 1 || entries.first?.token.description != "View" {
                throw CodingError.malformed
            }
            ranges.removeAll(keepingCapacity: true)
            let ordered = entries.indices.dropFirst().allSatisfy {
                entries[$0 - 1].token.description.utf8.lexicographicallyPrecedes(entries[$0].token.description.utf8)
            }
            if ordered {
                try fields.out.patchCount(entries.count, at: version.count)
                swap(&out, &fields.out)
                for entry in entries { ranges.append(entry.value) }
                return true
            }
            let sorted = entries.sorted { $0.token.description.utf8.lexicographicallyPrecedes($1.token.description.utf8) }
            out.reset()
            out.bytes.append(contentsOf: version)
            try out.count(sorted.count)
            for (index, entry) in sorted.enumerated() {
                guard index == 0 || entry.token != sorted[index - 1].token else { throw CodingError.malformed }
                let start = out.bytes.count - entry.start
                out.bytes.append(contentsOf: fields.out.bytes[entry.start..<entry.value.upperBound])
                ranges.append((entry.value.lowerBound + start)..<(entry.value.upperBound + start))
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

    /// Writes the canonical bytes of a generated typed walk: each formal value straight from its
    /// native value, with no `TLAValue` except where the generated code projects one.
    struct TypedFields: _NativeProjectionSink {
        /// Each field's token, where its name starts, and its value's bytes.
        fileprivate var entries: [(token: TLAStateProjection.Token, start: Int, value: Range<Int>)] = []
        fileprivate var out = CanonicalWriter()

        /// Starts a record: the version and a field count that the encoder patches.
        fileprivate mutating func reset(version: Data) throws {
            entries.removeAll(keepingCapacity: true)
            out.reset()
            out.bytes.append(contentsOf: version)
            try out.count(0)
        }

        mutating func field<T>(_ token: TLAStateProjection.Token, _ value: T, _ write: (T, inout Self) throws -> Void) throws {
            let start = out.bytes.count
            try out.string(token.description)
            let valueStart = out.bytes.count
            try write(value, &self)
            entries.append((token, start, valueStart..<out.bytes.count))
        }

        mutating func projected(_ value: TLAValue) throws {
            try TLAStateProjection.validate(value, at: "")
            try out.value(value)
        }

        mutating func integer(_ value: Int) { out.integer(value) }

        mutating func boolean(_ value: Bool) { out.boolean(value) }

        mutating func string(_ value: String) throws { try out.text(3, value.utf8) }

        mutating func literal(_ value: _NativeFormalLiteral) throws {
            switch value.kind {
            case .string: try out.text(3, value.utf8)
            case .constant: try out.text(4, value.utf8)
            case .other: try out.value(value.value)
            case .invalid: try projected(value.value)
            }
        }

        mutating func record(_ layout: _NativeProjectionRecord, _ field: (Int, inout Self) throws -> Void) throws {
            guard let order = layout.canonicalOrder else { throw CodingError.malformed }
            let record = out.begin(order.isEmpty ? 6 : 7)
            try out.count(order.count)
            for index in order {
                try out.utf8(layout.utf8Names[index])
                try field(index, &self)
            }
            try out.finish(record)
        }

        mutating func tuple(_ count: Int, _ element: (Int, inout Self) throws -> Void) throws {
            let tuple = out.begin(6)
            try out.count(count)
            for position in 0..<count { try element(position, &self) }
            try out.finish(tuple)
        }

        mutating func sequence<C: Collection>(_ elements: C, _ write: (C.Element, inout Self) throws -> Void) throws {
            let tuple = out.begin(6)
            try out.count(elements.count)
            for element in elements { try write(element, &self) }
            try out.finish(tuple)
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

        mutating func function<S: Sequence, K, V>(
            _ entries: S, key: (K, inout Self) throws -> Void, value: (V, inout Self) throws -> Void
        ) throws where S.Element == (key: K, value: V) {
            let function = out.begin(8)
            let countOffset = out.bytes.count
            try out.count(0)
            let mark = out.mark
            for entry in entries {
                let start = out.bytes.count
                try key(entry.key, &self)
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

        mutating func integerFunction<S: Sequence, V>(_ entries: S, value: (V, inout Self) throws -> Void) throws
            where S.Element == (key: Int, value: V) {
            let function = out.begin(8)
            let countOffset = out.bytes.count
            try out.count(0)
            let mark = out.mark
            var count = 0
            var smallest = Int.max
            var largest = Int.min
            for entry in entries {
                let start = out.bytes.count
                out.integer(entry.key)
                let keyEnd = out.bytes.count
                try value(entry.value, &self)
                out.push(key: start..<keyEnd, extent: start..<out.bytes.count)
                count += 1
                smallest = min(smallest, entry.key)
                largest = max(largest, entry.key)
            }
            // n distinct keys in 1...n are exactly 1...n: a sequence, in key order, without its keys.
            // Positive keys sort by their bytes in numeric order. The empty function is the empty tuple.
            let sequence = count == 0 || (smallest >= 1 && largest <= count)
            let written = try out.sort(since: mark, duplicate: .duplicateFunctionKey, keepingKeys: !sequence)
            if sequence { out.bytes[function - 1] = 6 }
            try out.patchCount(written, at: countOffset)
            try out.finish(function)
        }

        mutating func stringFunction<S: Sequence, K, V>(
            _ entries: S, key: (K) -> String, value: (V, inout Self) throws -> Void
        ) throws where S.Element == (key: K, value: V) {
            let record = out.begin(7)
            let countOffset = out.bytes.count
            try out.count(0)
            let mark = out.mark
            for entry in entries {
                let name = key(entry.key)
                let start = out.bytes.count
                try out.string(name)
                try value(entry.value, &self)
                // Field names sort by their UTF-8 bytes, without the length prefix.
                out.push(key: (start + 4)..<(start + 4 + name.utf8.count), extent: start..<out.bytes.count)
            }
            let written = try out.sort(since: mark, duplicate: .malformed)
            // An empty function is the empty tuple.
            if written == 0 { out.bytes[record - 1] = 6 }
            try out.patchCount(written, at: countOffset)
            try out.finish(record)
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

    /// Map the positions and saved process values of a validated TLC state.
    /// Other fields, including any string equal to a label, stay byte-identical.
    static func mappingPosition(_ data: Data, _ projection: PositionProjection) throws -> Data {
        var cursor = Cursor(data: data)
        guard try cursor.take(8) == fullVersion else { throw CodingError.malformed }
        let count = try cursor.count()
        var fields: [(String, Data)] = []
        var pending = Dictionary(uniqueKeysWithValues: projection.processes.map { ($0.exported, $0) })
        var slots: [String: (slot: ProcessSlot, family: Bool)] = [:]
        var reserved = Set<String>()
        for process in projection.processes {
            for (field, slot) in process.slots {
                guard slots.updateValue((slot, process.family), forKey: field) == nil else { throw CodingError.malformed }
                reserved.formUnion([field, slot.native])
            }
            reserved.formUnion(process.procedure.map { Array($0.idle.keys) } ?? [])
            if let native = process.native { reserved.insert(native) }
        }
        for _ in 0..<count {
            let name = String(decoding: try cursor.stringBytes(), as: UTF8.self)
            if let process = pending.removeValue(forKey: name) {
                if let procedure = process.procedure {
                    for field in procedure.idle.keys {
                        var copy = cursor
                        fields.append((field, try copy.position(process, field: field)))
                    }
                }
                let value = try cursor.position(process)
                if let native = process.native { fields.append((native, value)) }
            } else if let saved = slots.removeValue(forKey: name) {
                let mapped = try cursor.savedValue(saved.slot, family: saved.family)
                fields.append((saved.slot.native, mapped))
            } else {
                guard !reserved.contains(name) else { throw CodingError.malformed }
                fields.append((name, try cursor.encodedValue()))
            }
        }
        guard pending.isEmpty, slots.isEmpty, cursor.atEnd else { throw CodingError.malformed }
        return try state(fields)
    }

    /// Upstream's one program counter over `ProcSet`, split into the port's position for each process.
    struct CounterSplit: Sendable {
        enum Members: Sendable {
            case single(TLAValue)
            case family(Set<TLAValue>)
        }
        struct Target: Sendable {
            let process: String
            let native: String
            let members: Members
            /// Upstream's label to the port's position. Empty when the process holds upstream's labels as they are;
            /// otherwise every label the process holds must be here.
            var labels: [TLAValue: TLAValue] = [:]

            func position(_ label: TLAValue) throws -> TLAValue {
                guard !labels.isEmpty else { return label }
                guard let position = labels[label] else {
                    throw ValidationEvidenceComparisonError.invalidEvidence("upstream label \(label) for \(process)")
                }
                return position
            }
        }
        let field: String
        let targets: [Target]
    }

    /// Replace upstream's program counter with one position per process. Every `ProcSet` id
    /// belongs to exactly one process; an id that none or two claim fails the comparison.
    static func splittingCounter(_ data: Data, _ split: CounterSplit) throws -> Data {
        func failure(_ detail: String) -> ValidationEvidenceComparisonError {
            .invalidEvidence("upstream \(split.field): \(detail)")
        }
        var cursor = Cursor(data: data)
        guard try cursor.take(8) == fullVersion else { throw CodingError.malformed }
        let count = try cursor.count()
        let natives = Set(split.targets.map(\.native))
        var fields: [(String, Data)] = []
        var counter: [TLAValue: TLAValue]?
        for _ in 0..<count {
            let name = String(decoding: try cursor.stringBytes(), as: UTF8.self)
            if name == split.field {
                counter = try cursor.scalarFunction()
            } else {
                guard !natives.contains(name) else { throw failure("the state already has \(name)") }
                fields.append((name, try cursor.encodedValue()))
            }
        }
        guard cursor.atEnd else { throw CodingError.malformed }
        guard var entries = counter else { throw failure("missing") }
        var writer = CanonicalWriter()
        for target in split.targets {
            let value: TLAValue
            switch target.members {
            case .single(let id):
                guard let label = entries.removeValue(forKey: id) else { throw failure("no id \(id) for \(target.process)") }
                value = try target.position(label)
            case .family(let members):
                var restricted: [TLAValue: TLAValue] = [:]
                for member in members {
                    guard let label = entries.removeValue(forKey: member) else {
                        throw failure("no id \(member) for \(target.process)")
                    }
                    restricted[member] = try target.position(label)
                }
                value = .function(restricted)
            }
            writer.reset()
            try writer.value(value)
            fields.append((target.native, Data(writer.bytes)))
        }
        guard entries.isEmpty else {
            throw failure("no process has ids \(entries.keys.map(\.description).sorted().joined(separator: ", "))")
        }
        return try state(fields)
    }

    private static func state(_ fields: [(String, Data)]) throws -> Data {
        var result = fullVersion
        try appendCount(fields.count, to: &result)
        for (name, value) in fields.sorted(by: { $0.0.utf8.lexicographicallyPrecedes($1.0.utf8) }) {
            try appendString(name, to: &result)
            result.append(value)
        }
        return result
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
        return try state(fields)
    }

    /// Compare complete reference states in the port's representation. Every tuple slot becomes
    /// exactly one named field. Preserve sequence order and restore canonical set order.
    static func mappingUpstreamTuples(_ data: Data, layouts: [String: PortCatalog.TupleRecord]) throws -> Data {
        guard !layouts.isEmpty else { return data }
        var cursor = Cursor(data: data)
        let version = try cursor.take(8)
        guard version == fullVersion || version == viewVersion else { throw CodingError.malformed }
        let count = try cursor.count()
        var output = Data(version)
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

    /// Compare complete reference states in the port's spelling of the same values: each listed string becomes
    /// the model value of that name, and each untagged union position becomes the port's tagged case. Applies
    /// after `mappingUpstreamTuples`, so a variant's path names the port's record fields.
    static func mappingUpstreamValues(_ data: Data, constants: Set<String>,
                                      variants: [String: PortCatalog.UntaggedVariant],
                                      values: [String: [TLAValue: TLAValue]] = [:]) throws -> Data {
        var seen: [String: Set<PortCatalog.UntaggedVariant.Kind>] = [:]
        return try mappingUpstreamValues(data, constants: constants, variants: variants, values: values, seen: &seen)
    }

    /// As above, and adds to `seen` each variant case that tagged a value, by variable.
    static func mappingUpstreamValues(_ data: Data, constants: Set<String>,
                                      variants: [String: PortCatalog.UntaggedVariant],
                                      values: [String: [TLAValue: TLAValue]],
                                      seen: inout [String: Set<PortCatalog.UntaggedVariant.Kind>]) throws -> Data {
        guard !constants.isEmpty || !variants.isEmpty || !values.isEmpty else { return data }
        for replacements in values.values {
            guard Set(replacements.values).count == replacements.count else { throw CodingError.malformed }
        }
        // Two cases with one tag would write two payload-free upstream values the same.
        for variant in variants.values {
            guard Set(variant.cases.values).count == variant.cases.count else { throw CodingError.malformed }
        }
        var cursor = Cursor(data: data)
        let version = try cursor.take(8)
        guard version == fullVersion || version == viewVersion else { throw CodingError.malformed }
        let count = try cursor.count()
        var out = CanonicalWriter()
        out.bytes.append(contentsOf: version)
        try out.count(count)
        var used = 0
        for _ in 0..<count {
            let name = String(decoding: try cursor.stringBytes(), as: UTF8.self)
            var value = try naming(constants, in: cursor.formalValue())
            if let replacements = values[name] {
                value = try replacing(replacements, images: Set(replacements.values), in: value)
            }
            if let variant = variants[name] {
                value = try tagging(value, as: variant, at: variant.path[...], seen: &seen[name, default: []])
                used += 1
            }
            try out.string(name)
            try out.value(value)
        }
        guard used == variants.count, cursor.atEnd else { throw CodingError.malformed }
        return Data(out.bytes)
    }

    /// Every case of every variant must have tagged at least one value of the complete reference graph: a case
    /// that never matched is a declaration nothing checked.
    static func requireEveryVariantCase(_ variants: [String: PortCatalog.UntaggedVariant],
                                        seen: [String: Set<PortCatalog.UntaggedVariant.Kind>]) throws {
        for (name, variant) in variants.sorted(by: { $0.key < $1.key }) {
            let unused = Set(variant.cases.keys).subtracting(seen[name] ?? [])
            guard unused.isEmpty else {
                throw ValidationEvidenceComparisonError.invalidEvidence(
                    "variant cases of \(name) never matched: \(unused.compactMap { variant.cases[$0] }.sorted())")
            }
        }
    }

    /// Every listed value, wherever it sits in the variable, becomes the port's spelling of it. A value the table
    /// does not list must not come out equal to one of its outputs: upstream would then have two values the port
    /// spells one way, so that is malformed. By induction this keeps the replacement one-to-one on every value.
    private static func replacing(_ replacements: [TLAValue: TLAValue], images: Set<TLAValue>,
                                  in value: TLAValue) throws -> TLAValue {
        if let replacement = replacements[value] { return replacement }
        let result: TLAValue
        switch value {
        case .int, .bool, .string, .constant:
            result = value
        case .set(let elements):
            let replaced = Set(try elements.map { try replacing(replacements, images: images, in: $0) })
            guard replaced.count == elements.count else { throw CodingError.malformed }
            result = .set(replaced)
        case .tuple(let elements):
            result = .tuple(try elements.map { try replacing(replacements, images: images, in: $0) })
        case .record(let record):
            result = .record(TLARecord(try record.fields.map {
                .init($0.name, try replacing(replacements, images: images, in: $0.value))
            }))
        case .function(let mapping):
            result = .function(try Dictionary(mapping.map {
                (try replacing(replacements, images: images, in: $0.key), try replacing(replacements, images: images, in: $0.value))
            }, uniquingKeysWith: { _, _ in throw CodingError.malformed }))
        }
        guard !images.contains(result) else { throw CodingError.malformed }
        return result
    }

    /// A string-keyed function shares the record encoding, so a listed name as a field would change the value's
    /// kind; that, and two values that become one, are malformed.
    private static func naming(_ constants: Set<String>, in value: TLAValue) throws -> TLAValue {
        guard !constants.isEmpty else { return value }
        switch value {
        case .string(let string):
            return constants.contains(string) ? .constant(string) : value
        case .constant(let name):
            // Upstream's own model value of a listed name would become one with the string of that name.
            guard !constants.contains(name) else { throw CodingError.malformed }
            return value
        case .int, .bool:
            return value
        case .set(let elements):
            let named = Set(try elements.map { try naming(constants, in: $0) })
            guard named.count == elements.count else { throw CodingError.malformed }
            return .set(named)
        case .tuple(let elements):
            return .tuple(try elements.map { try naming(constants, in: $0) })
        case .record(let record):
            guard !record.fields.contains(where: { constants.contains($0.name) }) else { throw CodingError.malformed }
            return .record(TLARecord(try record.fields.map { .init($0.name, try naming(constants, in: $0.value)) }))
        case .function(let mapping):
            return .function(try Dictionary(mapping.map { (try naming(constants, in: $0.key), try naming(constants, in: $0.value)) },
                                            uniquingKeysWith: { _, _ in throw CodingError.malformed }))
        }
    }

    private static func tagging(_ value: TLAValue, as variant: PortCatalog.UntaggedVariant,
                                at path: ArraySlice<PortCatalog.UntaggedVariant.Step>,
                                seen: inout Set<PortCatalog.UntaggedVariant.Kind>) throws -> TLAValue {
        guard let step = path.first else {
            let kind: PortCatalog.UntaggedVariant.Kind
            switch value {
            case .record: kind = .record
            case .int: kind = .integer
            case .set: kind = .set
            case .constant(let name):
                if let empty = variant.cases[.named(name)] {
                    seen.insert(.named(name))
                    return .record([CompiledVariantCase.defaultTagField: .string(empty)])
                }
                kind = .modelValue
            default: throw CodingError.malformed
            }
            guard let name = variant.cases[kind] else { throw CodingError.malformed }
            seen.insert(kind)
            return .record([CompiledVariantCase.defaultTagField: .string(name),
                            CompiledVariantCase.valuesField: .tuple([value])])
        }
        let rest = path.dropFirst()
        switch (step, value) {
        case (.values, .function(let mapping)):
            return .function(try mapping.mapValues { try tagging($0, as: variant, at: rest, seen: &seen) })
        case (.values, .tuple(let elements)):
            return .tuple(try elements.map { try tagging($0, as: variant, at: rest, seen: &seen) })
        case (.values, .record(let record)):
            return .record(TLARecord(try record.fields.map { .init($0.name, try tagging($0.value, as: variant, at: rest, seen: &seen)) }))
        case (.field(let name), .record(let record)):
            guard let field = record.value(named: name) else { throw CodingError.malformed }
            return .record(record.replacing(try tagging(field, as: variant, at: rest, seen: &seen), for: name))
        default:
            throw CodingError.malformed
        }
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

        /// The formal value one canonical encoding names. A function on strings decodes as the record it shares
        /// bytes with, and an empty function as the empty tuple.
        mutating func formalValue() throws -> TLAValue {
            let tag = try byte()
            let length = try count()
            guard length <= data.count - offset else { throw CodingError.malformed }
            let end = offset + length
            let value: TLAValue
            switch tag {
            case 1:
                guard length == 8 else { throw CodingError.malformed }
                value = .int(Int(Int64(bitPattern: try take(8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) })))
            case 2:
                guard length == 1 else { throw CodingError.malformed }
                switch try byte() {
                case 0: value = .bool(false)
                case 1: value = .bool(true)
                default: throw CodingError.malformed
                }
            case 3, 4:
                guard let text = String(data: try take(length), encoding: .utf8) else { throw CodingError.malformed }
                value = tag == 3 ? .string(text) : .constant(text)
            case 5, 6:
                let members = try count()
                var elements: [TLAValue] = []
                for _ in 0..<members { elements.append(try formalValue()) }
                value = tag == 5 ? .set(Set(elements)) : .tuple(elements)
            case 7:
                let members = try count()
                var fields: [TLARecord.Field] = []
                for _ in 0..<members {
                    let name = String(decoding: try stringBytes(), as: UTF8.self)
                    fields.append(.init(name, try formalValue()))
                }
                value = .record(TLARecord(fields))
            case 8:
                let members = try count()
                var mapping: [TLAValue: TLAValue] = [:]
                for _ in 0..<members {
                    let key = try formalValue()
                    guard mapping.updateValue(try formalValue(), forKey: key) == nil else { throw CodingError.malformed }
                }
                value = .function(mapping)
            default:
                throw CodingError.malformed
            }
            guard offset == end else { throw CodingError.malformed }
            return value
        }

        mutating func position(_ projection: PositionProjection.Process, field: String? = nil) throws -> Data {
            func write(_ cursor: inout Cursor, _ output: inout Data) throws {
                guard try cursor.byte() == 3 else { throw CodingError.malformed }
                let name = String(decoding: try cursor.stringBytes(), as: UTF8.self)
                let label = try projection.position(name)
                if let field {
                    guard let saved = projection.procedure?.values(at: label)[field] else { throw CodingError.malformed }
                    var writer = CanonicalWriter()
                    try writer.value(saved)
                    output.append(contentsOf: writer.bytes)
                } else {
                    output.append(3)
                    try CanonicalBinaryState.appendString(label, to: &output)
                }
            }
            if projection.family { return try mapFunction(write) }
            var result = Data()
            try write(&self, &result)
            return result
        }

        /// A function whose keys and values are integers, Booleans, strings or model values.
        mutating func scalarFunction() throws -> [TLAValue: TLAValue] {
            let tag = try byte()
            guard (6...8).contains(tag) else { throw CodingError.malformed }
            let length = try count()
            let end = offset + length
            let members = try count()
            var result: [TLAValue: TLAValue] = [:]
            for index in 0..<members {
                let key: TLAValue
                switch tag {
                case 6: key = .int(index + 1)
                case 7: key = .string(String(decoding: try stringBytes(), as: UTF8.self))
                default: key = try scalar()
                }
                guard result.updateValue(try scalar(), forKey: key) == nil else { throw CodingError.malformed }
            }
            guard offset == end else { throw CodingError.malformed }
            return result
        }

        mutating func scalar() throws -> TLAValue {
            let tag = try byte()
            let length = try count()
            switch tag {
            case 1:
                guard length == 8 else { throw CodingError.malformed }
                let bits = try take(8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
                return .int(Int(Int64(bitPattern: bits)))
            case 2:
                guard length == 1 else { throw CodingError.malformed }
                let flag = try byte()
                guard flag <= 1 else { throw CodingError.malformed }
                return .bool(flag == 1)
            case 3: return .string(String(decoding: try take(length), as: UTF8.self))
            case 4: return .constant(String(decoding: try take(length), as: UTF8.self))
            default: throw CodingError.malformed
            }
        }

        mutating func savedValue(_ slot: ProcessSlot, family: Bool) throws -> Data {
            guard let missing = slot.encodedMissing else { return try encodedValue() }
            func wrap(_ cursor: inout Cursor, _ output: inout Data) throws {
                let value = try cursor.encodedValue()
                let absent = value == missing
                output.append(6)
                try CanonicalBinaryState.appendCount(4 + (absent ? 0 : value.count), to: &output)
                try CanonicalBinaryState.appendCount(absent ? 0 : 1, to: &output)
                if !absent { output.append(value) }
            }
            if family { return try mapFunction(wrap) }
            var output = Data()
            try wrap(&self, &output)
            return output
        }

        private mutating func mapFunction(_ map: (inout Cursor, inout Data) throws -> Void) throws -> Data {
            var result = Data()
            // A function is encoded as a tuple for keys 1...n, a record for
            // string keys or a key-value list otherwise. Preserve all keys.
            let tag = try byte()
            guard (6...8).contains(tag) else { throw CodingError.malformed }
            let length = try count()
            let end = offset + length
            let members = try count()
            var payload = Data()
            try CanonicalBinaryState.appendCount(members, to: &payload)
            for _ in 0..<members {
                if tag == 7 {
                    let key = try stringBytes()
                    try CanonicalBinaryState.appendCount(key.count, to: &payload)
                    payload.append(key)
                }
                if tag == 8 { payload.append(try encodedValue()) }
                try map(&self, &payload)
            }
            guard offset == end else { throw CodingError.malformed }
            result.append(tag)
            try CanonicalBinaryState.appendCount(payload.count, to: &result)
            result.append(payload)
            return result
        }

        mutating func mapTuple(containers: ArraySlice<PortCatalog.TupleRecord.Container>,
                               fields: [String], to output: inout Data) throws {
            let container = containers.first
            if container == .domain {
                try mapDomain(containers: containers.dropFirst(), fields: fields, to: &output)
                return
            }
            if container == .values {
                // Keys stay as they are, so their order does too.
                output.append(try mapFunction { cursor, payload in
                    try cursor.mapTuple(containers: containers.dropFirst(), fields: fields, to: &payload)
                })
                return
            }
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

        /// A function whose keys are tuples: map each key, keep its value, and restore key order.
        mutating func mapDomain(containers: ArraySlice<PortCatalog.TupleRecord.Container>,
                                fields: [String], to output: inout Data) throws {
            guard try byte() == 8 else { throw CodingError.malformed }
            let length = try count()
            guard length <= data.count - offset else { throw CodingError.malformed }
            let end = offset + length
            let members = try count()
            var entries = [(key: Data, value: Data)]()
            for _ in 0..<members {
                var key = Data()
                try mapTuple(containers: containers, fields: fields, to: &key)
                entries.append((key, try encodedValue()))
            }
            guard offset == end else { throw CodingError.malformed }
            var payload = Data()
            try CanonicalBinaryState.appendCount(members, to: &payload)
            for entry in entries.sorted(by: { $0.key.lexicographicallyPrecedes($1.key) }) {
                payload.append(entry.key)
                payload.append(entry.value)
            }
            output.append(8)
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

    /// A length-prefixed name from its UTF-8.
    mutating func utf8(_ value: [UInt8]) throws {
        try count(value.count)
        bytes.append(contentsOf: value)
    }

    mutating func integer(_ value: Int) {
        bytes.append(1)
        uint32(8)
        uint64(UInt64(bitPattern: Int64(value)))
    }

    mutating func boolean(_ value: Bool) {
        bytes.append(2)
        uint32(1)
        bytes.append(value ? 1 : 0)
    }

    /// A string (tag 3) or constant (tag 4) from its UTF-8.
    mutating func text<Bytes: Collection>(_ tag: UInt8, _ value: Bytes) throws where Bytes.Element == UInt8 {
        bytes.append(tag)
        try count(value.count)
        bytes.append(contentsOf: value)
    }

    var mark: Int { members.count }

    mutating func push(key: Range<Int>) { members.append(Member(key: key, extent: key)) }

    mutating func push(key: Range<Int>, extent: Range<Int>) { members.append(Member(key: key, extent: extent)) }

    /// Members pushed since `mark` are adjacent and end the buffer. Rewrites them in byte order of
    /// their keys and returns how many remain. Equal keys merge or throw.
    /// Without `keepingKeys`, each member keeps only the bytes after its key.
    mutating func sort(since mark: Int, duplicate: Duplicate, keepingKeys: Bool = true) throws -> Int {
        let count = members.count - mark
        guard count > 1 || (count == 1 && !keepingKeys) else {
            members.removeSubrange(mark...)
            return count
        }
        let start = min(members[mark].key.lowerBound, members[mark].extent.lowerBound)
        var pending = members
        members = []
        defer {
            pending.removeSubrange(mark...)
            members = pending
        }
        bytes.withUnsafeBufferPointer { buffer in
            pending[mark...].sort { Self.order($0.key, $1.key, in: buffer) < 0 }
        }
        scratch.removeAll(keepingCapacity: true)
        scratch.append(contentsOf: bytes[start...])
        bytes.removeSubrange(start...)
        var previous: Range<Int>?
        var written = 0
        for member in pending[mark...] {
            let key = (member.key.lowerBound - start)..<(member.key.upperBound - start)
            if let previous, scratch.withUnsafeBufferPointer({ Self.order(previous, key, in: $0) == 0 }) {
                switch duplicate {
                case .merge: continue
                case .malformed: throw CanonicalBinaryState.CodingError.malformed
                case .duplicateFunctionKey: throw CanonicalBinaryState.CodingError.duplicateFunctionKey
                }
            }
            let from = keepingKeys ? member.extent.lowerBound : member.key.upperBound
            bytes.append(contentsOf: scratch[(from - start)..<(member.extent.upperBound - start)])
            previous = key
            written += 1
        }
        return written
    }

    /// Byte order of two regions: their shared prefix by `memcmp`, then the shorter first.
    private static func order(_ left: Range<Int>, _ right: Range<Int>, in buffer: UnsafeBufferPointer<UInt8>) -> Int {
        let shared = min(left.count, right.count)
        if shared > 0, let base = buffer.baseAddress {
            let prefix = memcmp(base + left.lowerBound, base + right.lowerBound, shared)
            if prefix != 0 { return Int(prefix) }
        }
        return left.count - right.count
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
