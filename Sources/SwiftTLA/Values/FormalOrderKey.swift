/// A formal value with every set and function already put in TLA+'s order.
///
/// `TLAValue.<` sorts the members of both sets each time it compares two sets. A sort of many set-valued members
/// builds one key for each member and compares the keys, which sort nothing. Two keys compare as their values do.
@usableFromInline
indirect enum _FormalOrderKey {
    case int(Int)
    case bool(Bool)
    case string(String)
    case set([_FormalOrderKey])
    case tuple([_FormalOrderKey])
    case record([(name: String, value: _FormalOrderKey)])
    case function([(key: _FormalOrderKey, value: _FormalOrderKey)])
    case constant(String)

    @usableFromInline
    init(_ value: TLAValue) {
        switch value {
        case .int(let value): self = .int(value)
        case .bool(let value): self = .bool(value)
        case .string(let value): self = .string(value)
        case .constant(let value): self = .constant(value)
        case .set(let members): self = .set(members.map(Self.init).sorted { $0.precedes($1) })
        case .tuple(let members): self = .tuple(members.map(Self.init))
        case .record(let record): self = .record(record.fields.map { (name: $0.name, value: Self($0.value)) })
        case .function(let entries):
            self = .function(entries.map { (key: Self($0.key), value: Self($0.value)) }.sorted { $0.key.precedes($1.key) })
        }
    }

    @usableFromInline
    func precedes(_ other: Self) -> Bool { compared(to: other) < 0 }

    /// Negative when this value comes first, zero when the two are the same value, positive otherwise.
    private func compared(to other: Self) -> Int {
        switch (self, other) {
        case (.int(let left), .int(let right)): left < right ? -1 : (left == right ? 0 : 1)
        case (.bool(let left), .bool(let right)): (left ? 1 : 0) - (right ? 1 : 0)
        case (.string(let left), .string(let right)), (.constant(let left), .constant(let right)): Self.compare(left, right)
        case (.set(let left), .set(let right)), (.tuple(let left), .tuple(let right)): Self.compare(left, right)
        case (.record(let left), .record(let right)):
            Self.compare(left, right) { first, second in
                let names = Self.compare(first.name, second.name)
                return names != 0 ? names : first.value.compared(to: second.value)
            }
        case (.function(let left), .function(let right)):
            Self.compare(left, right) { first, second in
                let keys = first.key.compared(to: second.key)
                return keys != 0 ? keys : first.value.compared(to: second.value)
            }
        default: kind - other.kind
        }
    }

    /// The place of each kind of value, as in `TLAValue.<`.
    private var kind: Int {
        switch self {
        case .int: 0
        case .bool: 1
        case .string: 2
        case .set: 3
        case .tuple: 4
        case .record: 5
        case .function: 6
        case .constant: 7
        }
    }

    private static func compare(_ left: String, _ right: String) -> Int {
        if FormalStringIdentity.less(left, right) { return -1 }
        return FormalStringIdentity.less(right, left) ? 1 : 0
    }

    private static func compare(_ left: [Self], _ right: [Self]) -> Int {
        compare(left, right) { $0.compared(to: $1) }
    }

    /// The first difference decides; with none, the shorter list comes first.
    private static func compare<Member>(_ left: [Member], _ right: [Member], by order: (Member, Member) -> Int) -> Int {
        for (first, second) in zip(left, right) {
            let result = order(first, second)
            if result != 0 { return result }
        }
        return left.count < right.count ? -1 : (left.count == right.count ? 0 : 1)
    }
}

/// A collection that builds its key from its members' keys, without a formal value of the whole collection between.
@usableFromInline
protocol _FormalOrderKeyed {
    var _formalOrderKey: _FormalOrderKey { get }
}

extension _FormalOrderKey {
    /// The key of `value`: the key of `value.tlaValue`, built member by member where the value is a set or an array.
    @usableFromInline
    static func of<Value: TLAValueType>(_ value: Value) -> Self {
        if let keyed = value as? any _FormalOrderKeyed { return keyed._formalOrderKey }
        return Self(value.tlaValue)
    }

    /// The members of a set in order. Members with one formal value count once, as in the set's formal value.
    fileprivate static func members(_ keys: [Self]) -> Self {
        let ordered = keys.sorted { $0.precedes($1) }
        var distinct: [Self] = []
        distinct.reserveCapacity(ordered.count)
        for key in ordered where distinct.last.map({ $0.compared(to: key) != 0 }) ?? true { distinct.append(key) }
        return .set(distinct)
    }
}

extension Set: _FormalOrderKeyed where Element: TLAValueType {
    @usableFromInline var _formalOrderKey: _FormalOrderKey { .members(map { .of($0) }) }
}

extension Array: _FormalOrderKeyed where Element: TLAValueType {
    @usableFromInline var _formalOrderKey: _FormalOrderKey { .tuple(map { .of($0) }) }
}
