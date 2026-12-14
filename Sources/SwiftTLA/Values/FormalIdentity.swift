/// Formal identity through typed storage.
///
/// `TLAValueType._formallyEqual` gives the same answer as comparing `tlaValue`, and
/// `TLAValueType._formalHash` feeds a hasher with a function of the formal value alone: two
/// values of any two types whose formal values are equal feed the same input. A type that
/// stores its formal structure answers both without building a `TLAValue`; any other type
/// keeps the formal value as its witness.
@_documentation(visibility: internal)
public enum _FormalHash {
    // One tag per `TLAValue` case. Computed constants, so a client inlines them without a lazy global.
    @inlinable package static var tagInteger: UInt8 { 0 }
    @inlinable package static var tagBoolean: UInt8 { 1 }
    @inlinable package static var tagString: UInt8 { 2 }
    @inlinable package static var tagSet: UInt8 { 3 }
    @inlinable package static var tagTuple: UInt8 { 4 }
    @inlinable package static var tagRecord: UInt8 { 5 }
    @inlinable package static var tagFunction: UInt8 { 6 }
    @inlinable package static var tagConstant: UInt8 { 7 }

    /// The canonical input of a formal value.
    public static func combine(_ value: TLAValue, into hasher: inout Hasher) {
        switch value {
        case .int(let value): integer(value, into: &hasher)
        case .bool(let value): boolean(value, into: &hasher)
        case .string(let value): string(value, into: &hasher)
        case .constant(let value): constant(value, into: &hasher)
        case .set(let members):
            let fresh = Hasher()
            var unordered = 0
            for member in members {
                var memberHasher = fresh
                combine(member, into: &memberHasher)
                unordered ^= memberHasher.finalize()
            }
            set(count: members.count, unordered: unordered, into: &hasher)
        case .tuple(let elements):
            tuple(count: elements.count, into: &hasher)
            for element in elements { combine(element, into: &hasher) }
        case .record(let record):
            // `TLARecord` keeps its fields in formal name order.
            self.record(namesWord: recordNamesWord(record.fields.map(\.name)), into: &hasher)
            for field in record.fields { combine(field.value, into: &hasher) }
        case .function(let entries):
            let fresh = Hasher()
            var unordered = 0
            for (key, value) in entries {
                var entryHasher = fresh
                combine(key, into: &entryHasher)
                combine(value, into: &entryHasher)
                unordered ^= entryHasher.finalize()
            }
            function(count: entries.count, unordered: unordered, into: &hasher)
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

    /// The input of a formal string: its tag, then the seedless word of its UTF-8 bytes.
    @inlinable public static func string(_ value: String, into hasher: inout Hasher) {
        hasher.combine(tagString)
        hasher.combine(stringWord(value))
    }

    /// The input of a model value (a TLA+ constant): its tag, then the seedless word of its UTF-8 bytes.
    @inlinable public static func constant(_ value: String, into hasher: inout Hasher) {
        hasher.combine(tagConstant)
        hasher.combine(stringWord(value))
    }

    @inlinable public static func tuple(count: Int, into hasher: inout Hasher) {
        hasher.combine(tagTuple)
        hasher.combine(count)
    }

    /// Starts a record whose field names, in formal name order, have the word `namesWord`
    /// (`recordNamesWord`); the field values follow in the same order.
    @inlinable public static func record(namesWord: UInt64, into hasher: inout Hasher) {
        hasher.combine(tagRecord)
        hasher.combine(namesWord)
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

    // MARK: Seedless words

    // FNV-1a over bytes, then the MurmurHash3 64-bit finalizer so every input bit reaches every
    // output bit. The word depends on the bytes alone and is the same in every process and on
    // every platform, so the compiler may compute it ahead of time and emit it as a literal.
    @usableFromInline package static var wordBasis: UInt64 { 0xcbf2_9ce4_8422_2325 }
    @usableFromInline package static var wordPrime: UInt64 { 0x0000_0100_0000_01b3 }

    @inlinable package static func mixing(_ word: UInt64, _ byte: UInt8) -> UInt64 {
        (word ^ UInt64(byte)) &* wordPrime
    }

    @inlinable package static func finalized(_ word: UInt64) -> UInt64 {
        var word = word
        word ^= word >> 33
        word &*= 0xff51_afd7_ed55_8ccd
        word ^= word >> 33
        word &*= 0xc4ce_b9fe_1a85_ec53
        word ^= word >> 33
        return word
    }

    /// The seedless word of a formal string's UTF-8 bytes. Formal strings are equal exactly when
    /// their bytes are, so equal formal strings have equal words.
    @inlinable public static func stringWord(_ value: String) -> UInt64 {
        var word = wordBasis
        for byte in value.utf8 { word = mixing(word, byte) }
        return finalized(word)
    }

    /// The seedless word of a record's field names in formal name order: the count, then each
    /// name's UTF-8 bytes followed by `0xFF`, a byte that never occurs in UTF-8.
    public static func recordNamesWord<Names: Collection>(_ names: Names) -> UInt64 where Names.Element == String {
        var word = wordBasis
        var count = UInt64(names.count)
        for _ in 0..<8 {
            word = mixing(word, UInt8(truncatingIfNeeded: count))
            count >>= 8
        }
        for name in names {
            for byte in name.utf8 { word = mixing(word, byte) }
            word = mixing(word, 0xFF)
        }
        return finalized(word)
    }

    // MARK: Precomputed inputs of finite enumerations

    /// The canonical input of one formal value, computed once. A string or model value keeps its
    /// tag and word; any other value keeps the value and feeds `combine(_:into:)`.
    public enum Input: Sendable {
        case word(tag: UInt8, word: UInt64)
        case value(TLAValue)

        public init(_ value: TLAValue) {
            switch value {
            case .string(let string): self = .word(tag: _FormalHash.tagString, word: _FormalHash.stringWord(string))
            case .constant(let string): self = .word(tag: _FormalHash.tagConstant, word: _FormalHash.stringWord(string))
            default: self = .value(value)
            }
        }
    }

    /// Feeds the same input as `combine(_:into:)` of the formal value `input` was made from.
    @inlinable public static func combine(_ input: Input, into hasher: inout Hasher) {
        switch input {
        case .word(let tag, let word):
            hasher.combine(tag)
            hasher.combine(word)
        case .value(let value):
            combine(value, into: &hasher)
        }
    }

    /// The precomputed inputs of `values`, in order.
    public static func inputs<Value: TLAValueType>(of values: [Value]) -> [Input] {
        values.map { Input($0.tlaValue) }
    }

    /// For each of `values`, the position of the first value with an equal formal value, so two
    /// values are formally equal exactly when their classes are equal.
    public static func equalityClasses<Value: TLAValueType>(of values: [Value]) -> [Int] {
        let formal = values.map(\.tlaValue)
        return formal.indices.map { index in formal[..<index].firstIndex(of: formal[index]) ?? index }
    }
}

/// What a type's formal values can be, decided from the type alone.
///
/// `tags` has one bit for each `TLAValue` case (in `_FormalHash` tag order) that a value of the
/// type may take. For record values, `recordNames` has bit `namesWord & 63` set for the names word
/// (`_FormalHash.recordNamesWord`) of each field-name list the records may have. A kind may
/// describe more values than the type has, never fewer: `.any` is right for every type.
///
/// Two kinds that cannot describe one formal value are disjoint: no common tag, or records only
/// and no common names bit. Equal formal values have the same case and, for records, the same
/// field names, hence the same names word and bit, so values of disjoint kinds are never equal.
/// Every member is a constant or a bitwise expression of constants, so a specialised caller folds
/// the test away.
@_documentation(visibility: internal)
public struct _FormalKind: Sendable, Equatable {
    public let tags: UInt8
    public let recordNames: UInt64

    @inlinable public init(tags: UInt8, recordNames: UInt64) {
        self.tags = tags
        self.recordNames = recordNames
    }

    @inlinable package static func tagged(_ tag: UInt8) -> Self { Self(tags: 1 << tag, recordNames: 0) }

    @inlinable public static var any: Self { Self(tags: 0xFF, recordNames: ~0) }
    @inlinable public static var integer: Self { tagged(_FormalHash.tagInteger) }
    @inlinable public static var boolean: Self { tagged(_FormalHash.tagBoolean) }
    @inlinable public static var string: Self { tagged(_FormalHash.tagString) }
    @inlinable public static var constant: Self { tagged(_FormalHash.tagConstant) }
    @inlinable public static var set: Self { tagged(_FormalHash.tagSet) }
    @inlinable public static var function: Self { tagged(_FormalHash.tagFunction) }

    /// Records whose field names, in formal name order, have the word `namesWord`.
    @inlinable public static func record(namesWord: UInt64) -> Self {
        Self(tags: 1 << _FormalHash.tagRecord, recordNames: 1 << (namesWord & 63))
    }

    /// The values of either kind.
    @inlinable public func union(_ other: Self) -> Self {
        Self(tags: tags | other.tags, recordNames: recordNames | other.recordNames)
    }

    /// False when no formal value is described by both kinds.
    @inlinable public func mayShareValue(with other: Self) -> Bool {
        let common = tags & other.tags
        if common == 0 { return false }
        if common == 1 << _FormalHash.tagRecord { return recordNames & other.recordNames != 0 }
        return true
    }
}

extension TLAValueType {
    /// A type that does not state its kind may have any formal value.
    @inlinable public static var _formalKind: _FormalKind { .any }
    @inlinable public static func _formallyEqual(_ lhs: Self, _ rhs: Self) -> Bool { lhs.tlaValue == rhs.tlaValue }
    @inlinable public static func _formalHash(_ value: Self, into hasher: inout Hasher) {
        _FormalHash.combine(value.tlaValue, into: &hasher)
    }
}

extension FormalCollectionElement {
    /// A declared collection identity is the type's formal equality.
    @inlinable public static func _formallyEqual(_ lhs: Self, _ rhs: Self) -> Bool { equal(lhs, rhs) }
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

/// A checked VIEW value used as a seen-state key. Source validity has already been checked
/// by the compiler and the machine's typed state boundary.
@_documentation(visibility: internal)
public struct _NativeViewKey<Value: TLAValueType>: Hashable, Sendable {
    public let value: Value

    @inlinable public init(_ value: Value) { self.value = value }

    @inlinable public static func == (lhs: Self, rhs: Self) -> Bool {
        Value._formallyEqual(lhs.value, rhs.value)
    }

    @inlinable public func hash(into hasher: inout Hasher) {
        Value._formalHash(value, into: &hasher)
    }
}

extension Int {
    @inlinable public static var _formalKind: _FormalKind { .integer }
    @inlinable public static func _formallyEqual(_ lhs: Int, _ rhs: Int) -> Bool { lhs == rhs }
    @inlinable public static func _formalHash(_ value: Int, into hasher: inout Hasher) { _FormalHash.integer(value, into: &hasher) }
}

extension String {
    @inlinable public static func _formallyEqual(_ lhs: String, _ rhs: String) -> Bool { lhs == rhs }
    /// Swift equality on strings is canonical equivalence, so the formal hash reads the NFC form.
    @inlinable public static func _formalHash(_ value: String, into hasher: inout Hasher) {
        _FormalHash.string(_nativeSwiftString(value), into: &hasher)
    }
}

extension Bool {
    @inlinable public static var _formalKind: _FormalKind { .boolean }
    @inlinable public static func _formallyEqual(_ lhs: Bool, _ rhs: Bool) -> Bool { lhs == rhs }
    @inlinable public static func _formalHash(_ value: Bool, into hasher: inout Hasher) { _FormalHash.boolean(value, into: &hasher) }
}
