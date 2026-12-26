import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct LiveClaimTripwire {
    private(set) var slot = 1

    @Action mutating func write(@In(0...1) value: Int) { slot = value + 1 }

    /// Reading this invariant traps on either live state, including the initial one.
    @Invariant var onlyForChecking: Bool { [true][slot] }
}
