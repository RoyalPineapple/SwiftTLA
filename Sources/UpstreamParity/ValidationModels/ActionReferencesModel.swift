import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "ActionReferences")
package struct ActionReferencesModel {
    private(set) package var count: Int = 0

    @Fair @TLAName("Advance") @Action mutating func advance(@In(1...2) amount: Int) throws {
        try require(count == 0)
        count = amount
    }

    @TLAName("Stay") @Action mutating func stay() throws {
        try require(count > 0)
    }

    @TLAName("CanAdvance") @Invariant var canAdvance: Bool {
        (1...2).contains { amount in isEnabled(.action(.advance(amount: amount))) } || count > 0
    }

    @TLAName("InRange") @Invariant var inRange: Bool { count >= 0 && count <= 2 }

    @TLAName("EventuallyAdvanced") @Temporal var eventuallyAdvanced: TemporalProperty { .eventually(count > 0) }
}
