// Claims over time, and a constraint on the search.
@TLAModel struct Lift {
    static let floors: Set<Int> = Set(0...2)

    private(set) var floor = 0
    private(set) var calls: Set<Int> = []
    private(set) var served = 0

    @Action mutating func call(@In(\Self.floors) from: Int) throws {
        try #when(from != floor)
        calls.insert(from)
    }

    // The lift goes to the lowest floor that called.
    @Action @Fair mutating func move() throws {
        try #when(!calls.isEmpty)
        let next = #choose(from: calls) { target in calls.allSatisfy { target <= $0 } }
        floor = next
        calls.remove(next)
        served += 1
    }

    @Invariant var neverCalledToItsOwnFloor: Bool { !calls.contains(floor) }
    // `served` grows for ever; the search stops going on from states past three.
    @Constraint var fewServed: Bool { served < 3 }
    @Temporal func theLowestCallIsServed(@In(\Self.floors) at: Int) -> TemporalProperty {
        .leadsTo(calls.contains(at) && calls.allSatisfy { at <= $0 }, floor == at || calls.contains { $0 < at })
    }
}

// Nothing makes `move` happen, so a call can wait for ever.
@TLAModel struct LiftUnfair {
    private(set) var floor = 0
    private(set) var called = false

    @Action mutating func call() throws {
        try #when(floor == 0)
        called = true
    }

    @Action mutating func move() throws {
        try #when(called)
        floor = 1
        called = false
    }

    @Temporal var theCallIsServed: TemporalProperty { .leadsTo(called, floor == 1) }
}
