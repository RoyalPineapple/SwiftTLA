import SwiftTLA
import SwiftTLAMacros

@TLAModel
public struct Seat {
    public private(set) var pending: Set<Int> = []
    public private(set) var booked: Set<Int> = []

    @Invariant public var oneSeat: Bool { booked.count <= 1 }
    @Invariant public var exclusiveReservation: Bool { pending.count + booked.count <= 1 }
}

@TLAModel
public struct BookableSeat {
    public private(set) var pending: Set<Int> = []
    public private(set) var booked: Set<Int> = []

    @Action public mutating func reserve() { pending.insert(1) }
    @Action public mutating func book() { booked.insert(1) }
    @TLAName("SingleBooking") @Invariant public var oneSeat: Bool { booked.count <= 1 }
    @Invariant public var exclusiveReservation: Bool { pending.count + booked.count <= 1 }
}

@TLAModel
public struct CapacityLimit {
    public let capacity: Int
    public private(set) var booked: Set<Int> = []

    @Invariant public var withinCapacity: Bool { remaining >= 0 }
    @Invariant public var singleBooking: Bool { booked.count <= 1 }
    private var remaining: Int { capacity - booked.count }
}
