import SwiftTLA
import SwiftTLAMacros

@TLAModel
public struct Seat {
    public private(set) var pending: Set<Int> = []
    public private(set) var booked: Set<Int> = []

    @Invariant public var oneSeat: Bool { booked.count <= 1 }
    @Invariant public var exclusiveReservation: Bool { pending.count + booked.count <= 1 }
}
