import SeatPolicyLibrary
import SwiftTLA
import SwiftTLAMacros

@attached(member, names: arbitrary)
@attached(memberAttribute)
@attached(extension, conformances: ModelDefinition, StateMachine, ConfiguredGeneratedModel)
macro TicketModel() = #externalMacro(module: "TicketBookingPlugin", type: "TicketBookingPlugin.ModelMacro")

/// Two buyers, one seat. The policy library decides when a purchase may start.
@TicketModel
public struct TicketOffice {
    public let reserveFirst: Bool
    public var pending: Set<Int> = []
    public var booked: Set<Int> = []

    static let buyers = 1...2

    @Action("begin") mutating func begin(@In(Self.buyers) buyer: Int) {
        require(booked.isEmpty)
        require(!pending.contains(buyer))
        require(SeatPolicy.mayBegin(reserveFirst, pending.isEmpty))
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
