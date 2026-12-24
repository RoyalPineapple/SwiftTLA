// Written by hand by DESIGN.md's rules from Register in Senders.swift.
//   kept value: it leaves in `value(v:)`. Nothing is dropped: the stand-in is the register itself.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct RegisterStandIn {
    @Outputs
    enum Output: Hashable, Sendable {
        case value(v: Bool)
    }

    private(set) var value = false

    @Action mutating func set(v: Bool) {
        value = v
    }

    @Action mutating func get() {
        outputs.value(v: value)
    }
}
