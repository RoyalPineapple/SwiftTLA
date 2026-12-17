import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct FairProgressMatrix {
    var position: Int = 0

    @TLADomain(IntRange(0, through: 2)) let rule: Int
    @TLADomain(IntRange(2, through: 3)) let stateLimit: Int
    @TLADomain(IntRange(2, through: 3)) let edgeLimit: Int

    @Action("freeStep") mutating func freeStep() throws {
        try require(rule == 0 && position < 3)
        position += 1
    }

    @Action("weakStep", fairness: .weak) mutating func weakStep() throws {
        try require(rule == 1 && position < 3)
        position += 1
    }

    @Action("strongStep", fairness: .strong) mutating func strongStep() throws {
        try require(rule == 2 && position < 3)
        position += 1
    }

    @Constraint var withinStateLimit: Bool { position <= stateLimit }
    @ActionConstraint(on: \Self.position)
    func withinEdgeLimit(_ before: Int, _ after: Int) -> Bool { after <= edgeLimit }

    @Invariant("avoidOne") var avoidOne: Bool { position != 1 }
    @Temporal("alwaysAvoidOne") var alwaysAvoidOne: TemporalProperty { .always(position != 1) }
    @Temporal("reachEnd") var reachEnd: TemporalProperty { .eventually(position == 3) }
    @Temporal("startToEnd") var startToEnd: TemporalProperty { .leadsTo(position == 0, position == 3) }
    @Temporal("returnToEnd") var returnToEnd: TemporalProperty { .alwaysEventually(position == 3) }
    @Temporal("stayAtEnd") var stayAtEnd: TemporalProperty { .eventuallyAlways(position == 3) }
}
