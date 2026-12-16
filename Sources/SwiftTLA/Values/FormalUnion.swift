/// One formal value that may have either of two declared shapes.
///
/// `OneOf` preserves the underlying TLA+ value representation. Use
/// `assuming(_:)` where the algorithm's control
/// flow establishes the expected shape.
public enum OneOf<First: TLAValueType, Second: TLAValueType>: TLAValueType, Sendable {
    case first(First)
    case second(Second)

    public static var formalValueShape: FormalValueShape { .union(First.formalValueShape, Second.formalValueShape) }
    @inlinable public static var _formalKind: _FormalKind { First._formalKind.union(Second._formalKind) }

    public static var defaultValue: Self { .first(First.defaultValue) }

    /// The payload of the first alternative, when that alternative is present.
    public var firstValue: First? {
        if case .first(let value) = self { return value }
        return nil
    }

    /// The payload of the second alternative, when that alternative is present.
    public var secondValue: Second? {
        if case .second(let value) = self { return value }
        return nil
    }

    public init?(formalValue: TLAValue) {
        if let first = First(formalValue: formalValue) {
            self = .first(first)
        } else if let second = Second(formalValue: formalValue) {
            self = .second(second)
        } else {
            return nil
        }
    }

    public var tlaValue: TLAValue {
        switch self {
        case .first(let value): value.tlaValue
        case .second(let value): value.tlaValue
        }
    }

    /// Lifts a symbolic value into the first formal alternative.
    @_disfavoredOverload
    public static func first(_ value: some TypedExpression<First>) -> Expr<Self> {
        Expr(value.stateExpr)
    }

    /// Lifts a symbolic value into the second formal alternative.
    @_disfavoredOverload
    public static func second(_ value: some TypedExpression<Second>) -> Expr<Self> {
        Expr(value.stateExpr)
    }
}

// Written out rather than synthesized so a client module can specialise them: the same case and
// equal payloads are equal, and the hash feeds the case, then the payload.
extension OneOf: Equatable where First: Equatable, Second: Equatable {
    @inlinable public static func == (lhs: Self, rhs: Self) -> Bool {
        switch (lhs, rhs) {
        case (.first(let left), .first(let right)): left == right
        case (.second(let left), .second(let right)): left == right
        default: false
        }
    }
}
extension OneOf: Hashable where First: Hashable, Second: Hashable {
    @inlinable public func hash(into hasher: inout Hasher) {
        switch self {
        case .first(let payload):
            hasher.combine(0 as UInt8)
            hasher.combine(payload)
        case .second(let payload):
            hasher.combine(1 as UInt8)
            hasher.combine(payload)
        }
    }
}
extension OneOf: FormalRecordValue where First: FormalRecordValue, Second: FormalRecordValue {}

extension OneOf {
    @inlinable public static func _formallyEqual(_ lhs: Self, _ rhs: Self) -> Bool {
        switch (lhs, rhs) {
        case (.first(let left), .first(let right)): return First._formallyEqual(left, right)
        case (.second(let left), .second(let right)): return Second._formallyEqual(left, right)
        default:
            // Alternatives whose kinds are disjoint never share a formal value. A model's alternatives
            // are disjoint, and their kinds usually say so. Otherwise only values whose canonical
            // inputs hash alike can be equal, and their formal values decide.
            guard First._formalKind.mayShareValue(with: Second._formalKind) else { return false }
            var left = Hasher()
            var right = Hasher()
            _formalHash(lhs, into: &left)
            _formalHash(rhs, into: &right)
            return left.finalize() == right.finalize() && lhs.tlaValue == rhs.tlaValue
        }
    }

    /// The input of the payload alone: equal formal values in different alternatives hash alike.
    @inlinable public static func _formalHash(_ value: Self, into hasher: inout Hasher) {
        switch value {
        case .first(let payload): First._formalHash(payload, into: &hasher)
        case .second(let payload): Second._formalHash(payload, into: &hasher)
        }
    }
}

extension OneOf: _NativeSetIdentity, FormalCollectionElement {
    @inlinable public static func equal(_ lhs: Self, _ rhs: Self) -> Bool { _formallyEqual(lhs, rhs) }
    @inlinable public static func hash(_ value: Self, into hasher: inout Hasher) { _formalHash(value, into: &hasher) }
}

extension TypedExpression {
    /// Checks that the formal value has the requested shape before exposing it
    /// through a typed expression. A mismatched value fails during execution.
    public func assuming<Expected: TLAValueType>(_ type: Expected.Type) -> Expr<Expected> {
        Expr<Expected>(.assertView(stateExpr, Expected.formalValueShape))
    }
}
