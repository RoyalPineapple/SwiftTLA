import SwiftTLA
import SwiftTLAMacros

@TLAModel struct HallDesk {
    private(set) var issued = 0
    @Action mutating func issue() -> Int { issued = 1; return 1 }
}
@Fair @TLAModel struct HallCaller {
    @Linked var desk: HallDesk
    private(set) var got = 0
    @Process private mutating func ask() async throws { got = try await desk.issue() }
}
@TLAModel struct OwnedCallerHall {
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
