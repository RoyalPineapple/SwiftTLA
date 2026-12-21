// Helpers with several statements: `let`, `guard`, `if` and `switch` say which value is given.
@TLAModel struct Parcel {
    enum Size: CaseIterable { case small, medium, large }

    static let limit = 6

    private(set) var weight = 0
    private(set) var size = Size.small
    private(set) var paid = 0

    private func price(of size: Size, weighing weight: Int) -> Int {
        guard weight > 0 else { return 0 }
        let base = weight * 2
        switch size {
        case .small: return base
        case .medium, .large:
            if weight > 3 { return base + 5 }
            return base + 1
        }
    }

    var due: Int {
        let full = price(of: size, weighing: weight)
        if paid >= full { return 0 }
        return full - paid
    }

    @Action mutating func load(@In(1...2) more: Int) throws {
        try #when(weight + more <= Self.limit)
        weight += more
    }

    @Action mutating func resize(to next: Size) throws {
        try #when(next != size)
        size = next
    }

    @Action mutating func pay() throws {
        try #when(due > 0)
        paid += due > 4 ? 4 : due
    }

    @Invariant var neverOverpaid: Bool { paid <= price(of: .large, weighing: Self.limit) }
    @Invariant var dueIsWhatIsLeft: Bool { due == 0 || paid + due == price(of: size, weighing: weight) }
}

// `each` divides by a weight that starts at zero, behind a `let`.
@TLAModel struct ParcelUnguarded {
    private(set) var weight = 0
    private(set) var paid = 0

    var each: Int {
        let total = paid + 1
        return total / weight
    }

    @Action mutating func pay() throws {
        try #when(paid < 2)
        paid += 1
    }

    @Invariant var eachIsSmall: Bool { each <= 3 }
}
