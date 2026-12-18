import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct TemporalMembers {
    let members: Set<Int>
    private(set) var value = 1

    @Action("Stay") mutating func stay() { value = 1 }

    @Temporal("EveryMember") func everyMember(@In(\Self.members) member: Int) -> TemporalProperty {
        .alwaysEventually(value == member)
    }
}
