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

// Several seats match the choice, so which one Swift returns depends on the set's order.
@TLAModel struct SeatsAmbiguous {
    private(set) var free: Set<Int> = Set(1...3)
    private(set) var holder: Int?

    @Action mutating func take() throws {
        try #when(holder == nil)
        holder = #choose(from: free) { $0 >= 1 }
    }
}
