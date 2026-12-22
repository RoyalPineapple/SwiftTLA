@TLAModel struct Seats {
    private(set) var free: Set<Int> = Set(1...3)
    private(set) var holder: Int?

    @Action mutating func take() throws {
        try #when(holder == nil)
        try #when(!free.isEmpty)
        let pick = #choose(from: free) { seat in free.allSatisfy { other in seat <= other } }
        holder = pick
        free = free.subtracting(free.filter { $0 == pick })
    }

    @Action mutating func give() throws {
        if let seat = holder { free = free.union((1...3).filter { $0 == seat }) }
        holder = nil
    }

    @Invariant var heldSeatIsNotFree: Bool { holder == nil || !free.contains(holder!) }
}

// All three seats match. Swift always picks 1, the least passing formal value.
@TLAModel struct SeatsAmbiguous {
    private(set) var free: Set<Int> = Set(1...3)
    private(set) var holder: Int?

    @Action mutating func take() throws {
        try #when(holder == nil)
        holder = #choose(from: free) { $0 >= 1 }
    }

    @Invariant var choseFirst: Bool { holder == nil || holder == 1 }
}

// There is no seat above three. The definedness check fails before a turn can run.
@TLAModel struct SeatsUnavailable {
    private(set) var free: Set<Int> = Set(1...3)
    private(set) var holder: Int?

    @Action mutating func take() {
        holder = #choose(from: free) { $0 > 3 }
    }
}

// A different first element decides before length. Of two equal prefixes, take the shorter.
@TLAModel struct SmallestSequence {
    private(set) var selected: [Int] = []

    @Action mutating func pick() {
        selected = #choose(from: Set([[1], [0, 9, 2], [0, 9]])) { _ in true }
    }

    @Invariant var least: Bool { selected.isEmpty || selected == [0, 9] }
}
