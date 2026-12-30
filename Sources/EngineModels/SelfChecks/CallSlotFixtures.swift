import SwiftTLA
import SwiftTLAMacros

/// One sequential process has one outstanding site. Completion is distinct from a false answer.
@TLAModel
struct CallSlot {
    private(set) var site = 0
    private(set) var answered = false
    private(set) var won = false

    @Action mutating func begin(@In([1, 2]) at: Int) throws {
        try #when(!answered)
        let caller = WaitingCaller(live: site != 0, sameRoles: true, sameCopies: true, sameProcess: true, sameFamily: true)
        try #when(!AdmissionRules.hasOutstandingCall(requests: [caller], ready: []))
        site = at
    }

    @Action mutating func receive(@In([1, 2]) from: Int, @In([1, 2]) recipient: Int, value: Bool) throws {
        try #when(AdmissionRules.acceptsReply(operationMatches: from == 1, recipientMatches: site == recipient))
        site = 0
        answered = true
        won = value
    }

    @Action mutating func remove() throws {
        try #when(site != 0)
        site = 0
        answered = false
        won = false
    }

    @Invariant var completion: Bool { (!won || answered) && (!answered || site == 0) }
}
