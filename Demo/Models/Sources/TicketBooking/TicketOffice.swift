import SwiftTLA
import SwiftTLAMacros

/// Two buyers, one seat. `begin` starts a buyer's payment; `approve` or `decline` is the bank's answer.
/// A payment can finish after another buyer has started, so two payments can both be approved.
@TLAModel
public struct TicketOffice {
    /// The fix: while one buyer's payment is open, nobody else may begin.
    /// With `false`, `oneSeat` fails; with `true`, it holds.
    public let reserveFirst: Bool
    private(set) public var pending: Set<Int> = []
    private(set) public var booked: Set<Int> = []

    static let buyers = 1...2

    @Action mutating func begin(@SwiftTLA.In(Self.buyers) buyer: Int) throws {
        try #when(booked.isEmpty, "The seat is already booked")
        try #when(!pending.contains(buyer), "This buyer is already waiting for approval")
        try #when(!reserveFirst || pending.isEmpty, "Another buyer holds the reservation")
        pending.insert(buyer)
    }

    @Action mutating func approve(@SwiftTLA.In(Self.buyers) buyer: Int) throws {
        try #when(pending.contains(buyer), "This buyer is not waiting for approval")
        pending.remove(buyer)
        booked.insert(buyer)
    }

    @Action mutating func decline(@SwiftTLA.In(Self.buyers) buyer: Int) throws {
        try #when(pending.contains(buyer), "This buyer is not waiting for approval")
        pending.remove(buyer)
    }

    @Invariant var oneSeat: Bool { booked.count <= 1 }
}
