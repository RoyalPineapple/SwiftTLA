import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct TemporalMembers {
    let members: Set<Int>
    private(set) var value = 1

    @TLAName("Stay") @Action mutating func stay() { value = 1 }

    @TLAName("EveryMember") @Temporal func everyMember(@In(\Self.members) member: Int) -> TemporalProperty {
        .alwaysEventually(value == member)
    }
}
