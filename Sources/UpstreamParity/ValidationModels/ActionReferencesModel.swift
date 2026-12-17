import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "ActionReferences")
package struct ActionReferencesModel {
    package var count: Int = 0

    @Action("Advance", fairness: .weak) mutating func advance(@In(1...2) amount: Int) throws {
        try require(count == 0)
        count = amount
    }

    @Action("Stay") mutating func stay() throws {
        try require(count > 0)
    }

    @Invariant("CanAdvance") var canAdvance: Bool {
        (1...2).contains { amount in isEnabled(.action(.advance(amount: amount))) } || count > 0
    }

    @Invariant("InRange") var inRange: Bool { count >= 0 && count <= 2 }

    @Temporal("EventuallyAdvanced") var eventuallyAdvanced: TemporalProperty { .eventually(count > 0) }
}
