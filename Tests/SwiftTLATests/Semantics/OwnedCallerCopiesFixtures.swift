import SwiftTLA
import SwiftTLAMacros

/// Gives each caller one number.
@TLAModel
struct HallDesk {
    private(set) var issued = 0

    @Action mutating func issue() -> Int {
        issued = 1
        return 1
    }
}

/// Asks the hall's desk for a number from its process.
@Fair @TLAModel
struct HallCaller {
    @Linked var desk: HallDesk
    private(set) var got = 0

    @Process private mutating func ask() async throws {
        got = try await desk.issue()
    }
}

/// Owns its callers as copies, each made with the hall's desk. A caller can be closed while its call is still on the
/// desk's queues: the answer then goes to nobody, and a caller opened again under the same id starts fresh.
@TLAModel
struct OwnedCallerHall {
    @Linked var desk = HallDesk()
    @Owned private(set) var callers: [MemberID<HallCaller>: HallCaller] = [:]

    @Action mutating func open(_ id: MemberID<HallCaller>) throws {
        try #when(callers[id] == nil)
        callers[id] = HallCaller(desk: \Self.$desk)
    }

    @Action mutating func close(_ id: MemberID<HallCaller>) throws {
        try #when(callers[id] != nil)
        callers[id] = nil
    }
}
