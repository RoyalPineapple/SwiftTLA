import SwiftTLA
import SwiftTLAMacros

/// Two buyers, one seat. A payment can finish after another buyer has started.
@TLAModel
public struct TicketOffice {
    public let reserveFirst: Bool
    public var pending: Set<Int> = []
    public var booked: Set<Int> = []

    static let buyers = 1...2

    @Action("begin") mutating func begin(@In(Self.buyers) buyer: Int) {
        require(booked.isEmpty)
        require(!pending.contains(buyer))
        require(!reserveFirst || pending.isEmpty)
        pending.insert(buyer)
    }

    @Action("approve") mutating func approve(@In(Self.buyers) buyer: Int) {
        require(pending.contains(buyer))
        pending.remove(buyer)
        booked.insert(buyer)
    }

    @Action("decline") mutating func decline(@In(Self.buyers) buyer: Int) {
        require(pending.contains(buyer))
        pending.remove(buyer)
    }

    @Invariant("oneSeat") var oneSeat: Bool { booked.count <= 1 }
}
