/// The key of one copy of a member model held in a dictionary: `@Owned private(set) var devices: [MemberID<Device>: Device]`.
///
/// An id is opaque. Two ids are equal or not, and nothing else is known about them: a model cannot order them, count
/// with them or make one. The app makes a new one with `MemberID<Device>()`, with no limit, and sends it to the model as
/// an action's argument. A check bounds them: `#check(Hub.self, copies: [\.devices: 3])` takes every id parameter
/// over a pool of three ids. Because a model only compares ids, that covers every run that holds at most three ids at
/// once.
public struct MemberID<Model>: TLAKey, CustomStringConvertible {
    /// The id's number: the n-th id the app made, or the n-th id of a check's pool.
    @usableFromInline let number: Int

    /// A new id, unequal to every id the app made before it.
    public init() {
        number = memberIDCounter.withLock { count in
            count += 1
            return count
        }
    }

    /// The id numbered `number`.
    @usableFromInline package init(number: Int) {
        self.number = number
    }

    /// The ids of a check's pool, `count` of them.
    package static func pool(_ count: Int) -> [MemberID] {
        count > 0 ? (1...count).map(MemberID.init(number:)) : []
    }

    /// The model value of the id in TLA+ and in reports: the model's name and the id's number, `Device1`.
    public var description: String { "\(Model.self)\(number)" }
    public var tlaValue: TLAValue { .constant(description) }
    public static var defaultValue: MemberID { MemberID(number: 0) }
    public static var formalValueShape: FormalValueShape { .unsupported("member id") }
    @inlinable public static var _formalKind: _FormalKind { .constant }
    public static func _formallyEqual(_ lhs: MemberID, _ rhs: MemberID) -> Bool { lhs.number == rhs.number }
    public static func _formalHash(_ value: MemberID, into hasher: inout Hasher) {
        _FormalHash.constant(value.description, into: &hasher)
    }

    public init?(formalValue: TLAValue) {
        let prefix = "\(Model.self)"
        guard case .constant(let name) = formalValue, name.hasPrefix(prefix),
              let number = Int(name.dropFirst(prefix.count)) else { return nil }
        self.number = number
    }
}

private let memberIDCounter = Locked(0)

/// How many ids a check takes each `MemberID` parameter over, by the id's model: `copies: [\.devices: 3]` gives the
/// ids of `devices` a pool of three. The model that holds the dictionary lists its inputs inside `current`.
public struct MemberIDPools: Sendable {
    /// The size of each pool, by the model of its ids.
    var sizes: [ObjectIdentifier: Int] = [:]
    /// The bounds the check was given, by each dictionary member's path from the top model. Only a cache key reads it;
    /// a dictionary's copies are counted from the pool of their model.
    var bounds: [String: Int] = [:]

    /// During admission only, enumerate the actual ids supplied by the app alongside ordinary finite arguments.
    var sent: [TLAValue] = []

    @TaskLocal static var current = MemberIDPools()

    init() {}
}

/// The values a check takes a `MemberID` parameter over: the pool of the id's model. A parameter of an id type needs no
/// `@In`; the app may send any id, so every id is a member.
@_documentation(visibility: internal)
public func _memberIDPool<Model>(_: MemberID<Model>.Type) -> [MemberID<Model>] {
    let pools = MemberIDPools.current
    if let count = pools.sizes[ObjectIdentifier(Model.self)] { return MemberID.pool(count) }
    return pools.sent.compactMap(MemberID<Model>.init(formalValue:))
}
