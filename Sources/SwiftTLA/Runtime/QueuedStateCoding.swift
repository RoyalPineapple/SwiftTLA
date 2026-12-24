// A lossless compact byte form of a machine's state, for the checker's queue of states waiting to be expanded.
//
// The generated machine writes and reads its fields in declaration order (`_QueuedStateCoding`); the library owns
// how each value is written. The reader always knows the static type it expects, so values carry no type tags.
// The machine's configuration is not written: a decoded state takes it from the machine that decodes it.

/// What one queue's states share: each string, written once and then named by its number, and the
/// position tables of finite types. One queue owns it; it is not shared between threads.
@_documentation(visibility: internal)
public final class _QueuedStrings {
    private var numbers: [String: Int] = [:]
    private var strings: [String] = []
    fileprivate var finiteTables: [ObjectIdentifier: Any] = [:]

    public init() {}

    func number(_ string: String) -> (number: Int, isNew: Bool) {
        if let known = numbers[string] { return (known, false) }
        let number = strings.count
        numbers[string] = number
        strings.append(string)
        return (number, true)
    }

    func string(_ number: Int) throws -> String {
        guard number >= 0 && number < strings.count else { throw _QueuedStateDecodingError.malformed }
        return strings[number]
    }

    var count: Int { strings.count }

    /// Forgets the strings numbered `count` and later, which a write that failed had added.
    func forget(after count: Int) {
        while strings.count > count { numbers[strings.removeLast()] = nil }
    }

    /// Learns a string where it is first written. A table that wrote the string, or read it before, already knows it,
    /// so states can be read back in any order through the table that wrote them.
    func learn(_ string: String, as number: Int) throws {
        if number < strings.count, strings[number] == string { return }
        guard number == strings.count else { throw _QueuedStateDecodingError.malformed }
        numbers[string] = number
        strings.append(string)
    }
}

@_documentation(visibility: internal)
public enum _QueuedStateDecodingError: Error, Sendable {
    case malformed
    /// A value's type has no compact form. The checker keeps such machines whole.
    case unsupported(String)
}

@_documentation(visibility: internal)
public struct _QueuedStateWriter {
    public private(set) var bytes: [UInt8] = []
    let strings: _QueuedStrings

    public init(strings: _QueuedStrings) { self.strings = strings }

    public mutating func reset() { bytes.removeAll(keepingCapacity: true) }

    @inline(__always) mutating func unsigned(_ value: UInt) {
        var value = value
        while value >= 0x80 {
            bytes.append(UInt8(truncatingIfNeeded: value) | 0x80)
            value >>= 7
        }
        bytes.append(UInt8(value))
    }

    /// Zigzag, so small negative numbers stay short.
    @inline(__always) mutating func integer(_ value: Int) {
        unsigned(UInt(bitPattern: (value << 1) ^ (value >> (Int.bitWidth - 1))))
    }

    @inline(__always) mutating func byte(_ value: UInt8) { bytes.append(value) }

    /// The position of an enum's case, for generated enum codecs.
    @inline(__always) public mutating func _writeCase(_ index: Int) { unsigned(UInt(index)) }

    mutating func rawString(_ value: String) {
        let utf8 = value.utf8
        unsigned(UInt(utf8.count))
        bytes.append(contentsOf: utf8)
    }

    /// A string by number. The first time a string is written its text follows the number.
    mutating func sharedString(_ value: String) {
        let (number, isNew) = strings.number(value)
        unsigned(UInt(number) << 1 | (isNew ? 1 : 0))
        if isNew { rawString(value) }
    }
}

@_documentation(visibility: internal)
public struct _QueuedStateReader {
    private let bytes: [UInt8]
    public private(set) var position: Int
    let strings: _QueuedStrings

    public init(bytes: [UInt8], position: Int = 0, strings: _QueuedStrings) {
        self.bytes = bytes
        self.position = position
        self.strings = strings
    }

    public var isAtEnd: Bool { position >= bytes.count }

    @inline(__always) mutating func byte() throws -> UInt8 {
        guard position < bytes.count else { throw _QueuedStateDecodingError.malformed }
        defer { position += 1 }
        return bytes[position]
    }

    @inline(__always) mutating func unsigned() throws -> UInt {
        var result: UInt = 0
        var shift: UInt = 0
        while true {
            let next = try byte()
            guard shift < UInt(UInt.bitWidth) else { throw _QueuedStateDecodingError.malformed }
            result |= UInt(next & 0x7F) << shift
            if next < 0x80 { return result }
            shift += 7
        }
    }

    @inline(__always) mutating func integer() throws -> Int {
        let raw = try unsigned()
        return Int(bitPattern: raw >> 1) ^ -Int(bitPattern: raw & 1)
    }

    /// The position of an enum's case, for generated enum codecs.
    @inline(__always) public mutating func _readCase() throws -> Int { Int(truncatingIfNeeded: try unsigned()) }

    mutating func count() throws -> Int {
        let value = try unsigned()
        guard value <= UInt(bytes.count - position) * 8 + 64 else { throw _QueuedStateDecodingError.malformed }
        return Int(value)
    }

    mutating func rawString() throws -> String {
        let length = try count()
        guard length <= bytes.count - position else { throw _QueuedStateDecodingError.malformed }
        defer { position += length }
        return String(decoding: bytes[position..<position + length], as: UTF8.self)
    }

    mutating func sharedString() throws -> String {
        let tagged = try unsigned()
        let number = Int(tagged >> 1)
        if tagged & 1 == 1 {
            let string = try rawString()
            try strings.learn(string, as: number)
            return string
        }
        return try strings.string(number)
    }
}

/// A value the library writes in compact form itself. Every other value of a state is written by its finite domain,
/// its raw value or its formal value (see `_queuedEncode`).
@_documentation(visibility: internal)
public protocol _QueuedValue {
    func _queuedEncode(into writer: inout _QueuedStateWriter) throws
    static func _queuedDecode(from reader: inout _QueuedStateReader) throws -> Self
}

/// A generated machine that writes its state compactly. The checker uses it to queue states as bytes.
@_documentation(visibility: internal)
public protocol _QueuedStateCoding {
    /// Writes every field of the state, the compiler's own fields included, but not the configuration.
    func _encodeQueuedState(into writer: inout _QueuedStateWriter) throws
    /// The machine at the state `reader` holds, with this machine's configuration.
    func _decodingQueuedState(from reader: inout _QueuedStateReader) throws -> Self
}

// MARK: - Dispatch

/// A value whose type writes itself: chosen at compile time, so no cast at run time.
@_documentation(visibility: internal)
@inline(__always)
public func _queuedEncode<T: _QueuedValue>(_ value: T, into writer: inout _QueuedStateWriter) throws {
    try value._queuedEncode(into: &writer)
}

@_documentation(visibility: internal)
@inline(__always)
public func _queuedDecode<T: _QueuedValue>(from reader: inout _QueuedStateReader) throws -> T {
    try T._queuedDecode(from: &reader)
}

@_documentation(visibility: internal)
@inline(__always)
public func _queuedDecode<T: _QueuedValue>(_ type: T.Type, from reader: inout _QueuedStateReader) throws -> T {
    try T._queuedDecode(from: &reader)
}

/// A raw-value enum the compiler declares, such as where a process stands, writes its raw value.
extension _QueuedValue where Self: RawRepresentable, RawValue: _QueuedValue {
    public func _queuedEncode(into writer: inout _QueuedStateWriter) throws {
        try rawValue._queuedEncode(into: &writer)
    }
    public static func _queuedDecode(from reader: inout _QueuedStateReader) throws -> Self {
        guard let value = Self(rawValue: try RawValue._queuedDecode(from: &reader)) else {
            throw _QueuedStateDecodingError.malformed
        }
        return value
    }
}

/// Any other value: found at run time by what it is. Slower; a type the compiler or a macro declares should conform
/// to `_QueuedValue` instead.

/// Writes any value of a state. The order of the tries is the order of `_queuedDecode`.
@_documentation(visibility: internal)
public func _queuedEncode<T>(_ value: T, into writer: inout _QueuedStateWriter) throws {
    if let value = value as? any _QueuedValue {
        try value._queuedEncode(into: &writer)
    } else if let value = value as? any FiniteTLAValueDomain {
        try _queuedEncodeFinite(value, into: &writer)
    } else if let value = value as? any RawRepresentable {
        try _queuedEncodeRaw(value, into: &writer)
    } else if let value = value as? any TLAValueType {
        _queuedEncodeFormal(value.tlaValue, into: &writer)
    } else {
        throw _QueuedStateDecodingError.unsupported(String(reflecting: T.self))
    }
}

@_documentation(visibility: internal)
public func _queuedDecode<T>(from reader: inout _QueuedStateReader) throws -> T {
    try _queuedDecode(T.self, from: &reader)
}

@_documentation(visibility: internal)
public func _queuedDecode<T>(_ type: T.Type, from reader: inout _QueuedStateReader) throws -> T {
    if let type = type as? any _QueuedValue.Type {
        return try type._queuedDecode(from: &reader) as! T
    } else if let type = type as? any FiniteTLAValueDomain.Type {
        return try _queuedDecodeFinite(type, from: &reader) as! T
    } else if let type = type as? any RawRepresentable.Type {
        return try _queuedDecodeRaw(type, from: &reader) as! T
    } else if let type = type as? any TLAValueType.Type {
        let formal = try _queuedDecodeFormal(from: &reader)
        guard let value = type.init(formalValue: formal) else { throw _QueuedStateDecodingError.malformed }
        return value as! T
    }
    throw _QueuedStateDecodingError.unsupported(String(reflecting: T.self))
}

extension _QueuedStrings {
    /// The position of each value of a finite type, built once per queue.
    fileprivate func positions<T: FiniteTLAValueDomain>(_ type: T.Type) -> [T: Int] {
        if let table = finiteTables[ObjectIdentifier(type)] as? [T: Int] { return table }
        var table: [T: Int] = [:]
        for (index, value) in T.finiteValues.enumerated() where table[value] == nil { table[value] = index }
        finiteTables[ObjectIdentifier(type)] = table
        return table
    }

    fileprivate func values<T: FiniteTLAValueDomain>(_ type: T.Type) -> [T] {
        let key = ObjectIdentifier([T].self)
        if let values = finiteTables[key] as? [T] { return values }
        let values = T.finiteValues
        finiteTables[key] = values
        return values
    }
}

private func _queuedEncodeFinite<T: FiniteTLAValueDomain>(_ value: T, into writer: inout _QueuedStateWriter) throws {
    guard let index = writer.strings.positions(T.self)[value] else {
        throw _QueuedStateDecodingError.unsupported("a value outside \(T.self).finiteValues")
    }
    writer.unsigned(UInt(index))
}

private func _queuedDecodeFinite<T: FiniteTLAValueDomain>(_ type: T.Type, from reader: inout _QueuedStateReader) throws -> T {
    let values = reader.strings.values(T.self)
    let index = try reader.count()
    guard index < values.count else { throw _QueuedStateDecodingError.malformed }
    return values[index]
}

private func _queuedEncodeRaw<T: RawRepresentable>(_ value: T, into writer: inout _QueuedStateWriter) throws {
    try _queuedEncode(value.rawValue, into: &writer)
}

private func _queuedDecodeRaw<T: RawRepresentable>(_ type: T.Type, from reader: inout _QueuedStateReader) throws -> T {
    let raw: T.RawValue = try _queuedDecode(from: &reader)
    guard let value = T(rawValue: raw) else { throw _QueuedStateDecodingError.malformed }
    return value
}

// MARK: - Formal values

private enum FormalTag: UInt8 { case int, bool, string, set, tuple, record, function, constant }

private func _queuedEncodeFormal(_ value: TLAValue, into writer: inout _QueuedStateWriter) {
    switch value {
    case .int(let value):
        writer.byte(FormalTag.int.rawValue)
        writer.integer(value)
    case .bool(let value):
        writer.byte(FormalTag.bool.rawValue)
        writer.byte(value ? 1 : 0)
    case .string(let value):
        writer.byte(FormalTag.string.rawValue)
        writer.sharedString(value)
    case .constant(let value):
        writer.byte(FormalTag.constant.rawValue)
        writer.sharedString(value)
    case .set(let members):
        writer.byte(FormalTag.set.rawValue)
        writer.unsigned(UInt(members.count))
        for member in members { _queuedEncodeFormal(member, into: &writer) }
    case .tuple(let elements):
        writer.byte(FormalTag.tuple.rawValue)
        writer.unsigned(UInt(elements.count))
        for element in elements { _queuedEncodeFormal(element, into: &writer) }
    case .record(let record):
        writer.byte(FormalTag.record.rawValue)
        writer.unsigned(UInt(record.fields.count))
        for field in record.fields {
            writer.sharedString(field.name)
            _queuedEncodeFormal(field.value, into: &writer)
        }
    case .function(let mapping):
        writer.byte(FormalTag.function.rawValue)
        writer.unsigned(UInt(mapping.count))
        for (key, value) in mapping {
            _queuedEncodeFormal(key, into: &writer)
            _queuedEncodeFormal(value, into: &writer)
        }
    }
}

private func _queuedDecodeFormal(from reader: inout _QueuedStateReader) throws -> TLAValue {
    guard let tag = FormalTag(rawValue: try reader.byte()) else { throw _QueuedStateDecodingError.malformed }
    switch tag {
    case .int: return .int(try reader.integer())
    case .bool: return .bool(try reader.byte() != 0)
    case .string: return .string(try reader.sharedString())
    case .constant: return .constant(try reader.sharedString())
    case .set:
        let count = try reader.count()
        var members = Set<TLAValue>(minimumCapacity: count)
        for _ in 0..<count { members.insert(try _queuedDecodeFormal(from: &reader)) }
        return .set(members)
    case .tuple:
        let count = try reader.count()
        var elements: [TLAValue] = []
        elements.reserveCapacity(count)
        for _ in 0..<count { elements.append(try _queuedDecodeFormal(from: &reader)) }
        return .tuple(elements)
    case .record:
        let count = try reader.count()
        var fields: [TLARecord.Field] = []
        fields.reserveCapacity(count)
        for _ in 0..<count {
            let name = try reader.sharedString()
            fields.append(.init(name, try _queuedDecodeFormal(from: &reader)))
        }
        return .record(TLARecord(fields))
    case .function:
        let count = try reader.count()
        var mapping: [TLAValue: TLAValue] = [:]
        mapping.reserveCapacity(count)
        for _ in 0..<count {
            let key = try _queuedDecodeFormal(from: &reader)
            mapping[key] = try _queuedDecodeFormal(from: &reader)
        }
        return .function(mapping)
    }
}

// MARK: - Values the library writes itself

extension Int: _QueuedValue {
    public func _queuedEncode(into writer: inout _QueuedStateWriter) { writer.integer(self) }
    public static func _queuedDecode(from reader: inout _QueuedStateReader) throws -> Int { try reader.integer() }
}

extension Bool: _QueuedValue {
    public func _queuedEncode(into writer: inout _QueuedStateWriter) { writer.byte(self ? 1 : 0) }
    public static func _queuedDecode(from reader: inout _QueuedStateReader) throws -> Bool { try reader.byte() != 0 }
}

/// Raw UTF-8, so the exact Swift string comes back (a formal string would be normalized).
extension String: _QueuedValue {
    public func _queuedEncode(into writer: inout _QueuedStateWriter) { writer.sharedString(self) }
    public static func _queuedDecode(from reader: inout _QueuedStateReader) throws -> String { try reader.sharedString() }
}

extension Optional: _QueuedValue where Wrapped: _QueuedValue {
    public func _queuedEncode(into writer: inout _QueuedStateWriter) throws {
        switch self {
        case .none: writer.byte(0)
        case .some(let wrapped):
            writer.byte(1)
            try wrapped._queuedEncode(into: &writer)
        }
    }
    public static func _queuedDecode(from reader: inout _QueuedStateReader) throws -> Self {
        switch try reader.byte() {
        case 0: return .none
        case 1: return .some(try Wrapped._queuedDecode(from: &reader))
        default: throw _QueuedStateDecodingError.malformed
        }
    }
}

extension Array: _QueuedValue where Element: _QueuedValue {
    public func _queuedEncode(into writer: inout _QueuedStateWriter) throws {
        writer.unsigned(UInt(count))
        for element in self { try element._queuedEncode(into: &writer) }
    }
    public static func _queuedDecode(from reader: inout _QueuedStateReader) throws -> Self {
        let count = try reader.count()
        var result: Self = []
        result.reserveCapacity(count)
        for _ in 0..<count { result.append(try Element._queuedDecode(from: &reader)) }
        return result
    }
}

extension Set: _QueuedValue where Element: _QueuedValue {
    public func _queuedEncode(into writer: inout _QueuedStateWriter) throws {
        writer.unsigned(UInt(count))
        for element in self { try element._queuedEncode(into: &writer) }
    }
    public static func _queuedDecode(from reader: inout _QueuedStateReader) throws -> Self {
        let count = try reader.count()
        var result = Self(minimumCapacity: count)
        for _ in 0..<count {
            guard result.insert(try Element._queuedDecode(from: &reader)).inserted else {
                throw _QueuedStateDecodingError.malformed
            }
        }
        return result
    }
}

extension Dictionary: _QueuedValue where Key: _QueuedValue, Value: _QueuedValue {
    public func _queuedEncode(into writer: inout _QueuedStateWriter) throws {
        writer.unsigned(UInt(count))
        for (key, value) in self {
            try key._queuedEncode(into: &writer)
            try value._queuedEncode(into: &writer)
        }
    }
    public static func _queuedDecode(from reader: inout _QueuedStateReader) throws -> Self {
        let count = try reader.count()
        var result = Self(minimumCapacity: count)
        for _ in 0..<count {
            let key = try Key._queuedDecode(from: &reader)
            guard result.updateValue(try Value._queuedDecode(from: &reader), forKey: key) == nil else {
                throw _QueuedStateDecodingError.malformed
            }
        }
        return result
    }
}
