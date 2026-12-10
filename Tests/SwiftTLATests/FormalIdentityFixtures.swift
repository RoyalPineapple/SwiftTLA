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
