/// Formal identity through typed storage.
///
/// `TLAValueType._formallyEqual` gives the same answer as comparing `tlaValue`, and
/// `TLAValueType._formalHash` feeds a hasher with a function of the formal value alone: two
/// values of any two types whose formal values are equal feed the same input. A type that
/// stores its formal structure answers both without building a `TLAValue`; any other type
/// keeps the formal value as its witness.
@_documentation(visibility: internal)
public enum _FormalHash {
    // One tag per `TLAValue` case.
    @usableFromInline static let tagInteger: UInt8 = 0
    @usableFromInline static let tagBoolean: UInt8 = 1
    @usableFromInline static let tagString: UInt8 = 2
    @usableFromInline static let tagSet: UInt8 = 3
    @usableFromInline static let tagTuple: UInt8 = 4
    @usableFromInline static let tagRecord: UInt8 = 5
    @usableFromInline static let tagFunction: UInt8 = 6
    @usableFromInline static let tagConstant: UInt8 = 7

    /// The canonical input of a formal value.
    public static func combine(_ value: TLAValue, into hasher: inout Hasher) {
        switch value {
        case .int(let value): integer(value, into: &hasher)
        case .bool(let value): boolean(value, into: &hasher)
        case .string(let value):
            hasher.combine(tagString)
            FormalStringIdentity.hash(value, into: &hasher)
        case .constant(let value):
            hasher.combine(tagConstant)
            FormalStringIdentity.hash(value, into: &hasher)
        case .set(let members):
            hasher.combine(tagSet)
            hasher.combine(members.count)
            var unordered = 0
            for member in members {
                var memberHasher = Hasher()
                combine(member, into: &memberHasher)
                unordered ^= memberHasher.finalize()
            }
            hasher.combine(unordered)
        case .tuple(let elements):
            tuple(count: elements.count, into: &hasher)
            for element in elements { combine(element, into: &hasher) }
        case .record(let record):
            // `TLARecord` keeps its fields in formal name order.
            self.record(fieldCount: record.fields.count, into: &hasher)
            for field in record.fields {
                fieldName(field.name, into: &hasher)
                combine(field.value, into: &hasher)
            }
        case .function(let entries):
            hasher.combine(tagFunction)
            hasher.combine(entries.count)
            var unordered = 0
            for (key, value) in entries {
                var entryHasher = Hasher()
                combine(key, into: &entryHasher)
                combine(value, into: &entryHasher)
                unordered ^= entryHasher.finalize()
            }
            hasher.combine(unordered)
        }
    }

    @inlinable public static func integer(_ value: Int, into hasher: inout Hasher) {
        hasher.combine(tagInteger)
        hasher.combine(value)
    }

    @inlinable public static func boolean(_ value: Bool, into hasher: inout Hasher) {
        hasher.combine(tagBoolean)
        hasher.combine(value)
    }

    /// The input of a formal string; `FormalStringIdentity` hashes the Swift string.
    @inlinable public static func string(_ value: String, into hasher: inout Hasher) {
        hasher.combine(tagString)
        hasher.combine(value)
    }

    @inlinable public static func tuple(count: Int, into hasher: inout Hasher) {
        hasher.combine(tagTuple)
        hasher.combine(count)
    }

    /// Starts a record; its fields follow in formal name order, each as `fieldName` then the value.
    @inlinable public static func record(fieldCount: Int, into hasher: inout Hasher) {
        hasher.combine(tagRecord)
        hasher.combine(fieldCount)
    }

    /// The input of a record field name; `FormalStringIdentity` hashes the Swift string.
    @inlinable public static func fieldName(_ name: String, into hasher: inout Hasher) {
        hasher.combine(name)
    }

    /// A set of `count` members whose own inputs hash to `unordered` combined with `^`.
    @inlinable public static func set(count: Int, unordered: Int, into hasher: inout Hasher) {
        hasher.combine(tagSet)
        hasher.combine(count)
        hasher.combine(unordered)
    }

    /// A function of `count` entries whose key-then-value inputs hash to `unordered` combined with `^`.
    @inlinable public static func function(count: Int, unordered: Int, into hasher: inout Hasher) {
        hasher.combine(tagFunction)
        hasher.combine(count)
        hasher.combine(unordered)
    }
}

extension TLAValueType {
    public static func _formallyEqual(_ lhs: Self, _ rhs: Self) -> Bool { lhs.tlaValue == rhs.tlaValue }
    public static func _formalHash(_ value: Self, into hasher: inout Hasher) {
        _FormalHash.combine(value.tlaValue, into: &hasher)
    }
}

extension FormalCollectionElement {
    /// A declared collection identity is the type's formal equality.
    public static func _formallyEqual(_ lhs: Self, _ rhs: Self) -> Bool { equal(lhs, rhs) }
}

/// Formal equality of two values of a statically known type, as generated identities spell it.
@inlinable @inline(__always)
public func _formalValuesEqual<Value: TLAValueType>(_ lhs: Value, _ rhs: Value) -> Bool {
    Value._formallyEqual(lhs, rhs)
}

/// The canonical formal input of a value of a statically known type, as generated identities spell it.
@inlinable @inline(__always)
public func _combineFormalHash<Value: TLAValueType>(_ value: Value, into hasher: inout Hasher) {
    Value._formalHash(value, into: &hasher)
}

extension Int {
    public static func _formallyEqual(_ lhs: Int, _ rhs: Int) -> Bool { lhs == rhs }
    public static func _formalHash(_ value: Int, into hasher: inout Hasher) { _FormalHash.integer(value, into: &hasher) }
}

extension Bool {
    public static func _formallyEqual(_ lhs: Bool, _ rhs: Bool) -> Bool { lhs == rhs }
    public static func _formalHash(_ value: Bool, into hasher: inout Hasher) { _FormalHash.boolean(value, into: &hasher) }
}
