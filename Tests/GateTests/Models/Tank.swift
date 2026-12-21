// Settings: a `let` without a value is given when the model is made, through `init`.
@TLAModel struct Tank {
    enum Valve: CaseIterable { case inlet, outlet }

    let capacity: Int
    let open: Set<Valve>
    let step = 2

    private(set) var level: Int
    private(set) var drained = 0

    init(capacity: Int, open: Set<Valve>) {
        self.capacity = capacity
        self.open = open
        level = #anyOf(0...capacity)
    }

    var room: Int { capacity - level }

    @Action mutating func fill() throws {
        try #when(open.contains(.inlet) && room >= step)
        level += step
    }

    @Action mutating func drain() throws {
        try #when(open.contains(.outlet) && level > 0)
        level -= 1
        if drained < 1 { drained += 1 }
    }

    @Invariant var neverOverfull: Bool { level >= 0 && level <= capacity }
}
