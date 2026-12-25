import SwiftTLA
import SwiftTLAMacros

/// A value whose declared identity is finer than its formal value, so a comparison shows
/// which of the two it consulted: `Coarse(value: 11)` and `Coarse(value: 12)` share the
/// formal value 1 but differ under the declared identity.
struct Coarse: FormalCollectionElement, Hashable {
    let value: Int

    init(value: Int) { self.value = value }
    init?(formalValue: TLAValue) {
        guard case .int(let value) = formalValue else { return nil }
        self.value = value * 10
    }

    static var defaultValue: Self { Self(value: 0) }
    static var formalValueShape: FormalValueShape { .integer }
    var tlaValue: TLAValue { .int(value / 10) }

    static func equal(_ lhs: Self, _ rhs: Self) -> Bool { lhs.value == rhs.value }
    static func hash(_ value: Self, into hasher: inout Hasher) { hasher.combine(value.value) }
}

@_TLARecordValue
struct CoarseHolder: Hashable, Sendable, FormalCollectionElement {
    let coarse: Coarse
    let count: Int
}

/// Model values whose formal values are TLA+ constants. `shared` has the same formal value as
/// `OtherModelValue.shared`.
@_TLAFiniteEnum
enum ModelValue: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
    case first = "a", second = "NoHashVal", shared = "s"
    var tlaValue: TLAValue { .constant(rawValue) }
}

@_TLAFiniteEnum
enum OtherModelValue: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
    case other = "o", shared = "s"
    var tlaValue: TLAValue { .constant(rawValue) }
}

/// A finite enum without a declared identity whose cases `on` and `alsoOn` are one formal value,
/// and whose `count` case is not a string.
@_TLAFiniteEnum
enum Mode: Int, CaseIterable, FiniteTLAValueDomain {
    case on, alsoOn, off, count
    var tlaValue: TLAValue {
        switch self {
        case .on, .alsoOn: .string("on")
        case .off: .string("off")
        case .count: .int(2)
        }
    }
}

/// The formal value of `SignedBlockAlternativesModel.Signature` from a type that declares its
/// fields in the other order.
@_TLARecordValue
struct SignatureInOtherOrder: Hashable, Sendable, FormalCollectionElement {
    let signedWith: FormalString
    let data: FormalString
}

/// A record and a payload enum given `RawRepresentable` in an extension. The protocol's own `==` and hash read only
/// `rawValue`, the same for every value, so a check that used them would merge every state into one.
@_TLARecordValue
struct RawPoint: Hashable, Sendable { let x: Int }

extension RawPoint: RawRepresentable {
    var rawValue: Int { 0 }
    init?(rawValue: Int) { nil }
}

@_TLAVariantValue
enum RawSpot: Hashable, Sendable {
    case at(n: Int)
    case nowhere
}

extension RawSpot: RawRepresentable {
    var rawValue: Int { 0 }
    init?(rawValue: Int) { nil }
}
