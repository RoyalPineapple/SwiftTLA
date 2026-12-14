import Foundation

/// A string that keeps distinct UTF-8 spellings when read from a formal model.
package typealias FormalString = _NativeString

/// Native string storage that preserves an explicit formal encoding.
@_documentation(visibility: internal)
public struct _NativeString: FormalCollectionElement, Hashable, Sendable, Comparable, TLAValueType,
    ExpressibleByStringLiteral, ExpressibleByStringInterpolation, CustomStringConvertible {
    @usableFromInline package let value: String

    public init(sourceString value: String) {
        self.value = value.precomposedStringWithCanonicalMapping
    }
    @inlinable public init(formalString value: String) { self.value = value }
    public init(stringLiteral value: String) { self.init(sourceString: value) }
    public init(stringInterpolation value: String.StringInterpolation) {
        self.init(sourceString: String(stringInterpolation: value))
    }
    public init?(formalValue: TLAValue) {
        guard case .string(let value) = formalValue else { return nil }
        self.init(formalString: value)
    }
    public static var defaultValue: Self { Self(formalString: "") }
    public static var formalValueShape: FormalValueShape { .string }
    @inlinable public static var _formalKind: _FormalKind { .string }
    public var tlaValue: TLAValue { .string(value) }
    @inlinable public var formalString: String { value }
    public var description: String { value }

    @inlinable public static func == (lhs: Self, rhs: Self) -> Bool {
        FormalStringIdentity.equal(lhs.value, rhs.value)
    }
    @inlinable public static func equal(_ lhs: Self, _ rhs: Self) -> Bool { lhs == rhs }
    @inlinable public static func hash(_ value: Self, into hasher: inout Hasher) { value.hash(into: &hasher) }
    @inlinable public static func _formalHash(_ value: Self, into hasher: inout Hasher) {
        _FormalHash.string(value.value, into: &hasher)
    }
    @inlinable public static func < (lhs: Self, rhs: Self) -> Bool {
        FormalStringIdentity.less(lhs.value, rhs.value)
    }
    @inlinable public func hash(into hasher: inout Hasher) {
        FormalStringIdentity.hash(value, into: &hasher)
    }
}
