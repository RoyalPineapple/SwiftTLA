import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ReplyQuery {
    private(set) var ticket = 2

    @Action mutating func ask() -> Bool { return canInspect }

    @TLAName("InspectTicket")
    @Action mutating func inspect(@In(1...2) requested: Int) throws {
        try #when(requested == ticket)
    }

    @Action mutating func switchTicket() { ticket = 1 }

    var canInspect: Bool { isEnabled(.action(.inspect(requested: 2))) }
}
