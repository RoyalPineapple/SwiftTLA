// Structs of values: a state property can be a struct, and a step can change one part of it.
enum Size: CaseIterable { case small, large }

struct Parcel: Hashable {
    var size: Size
    var stamps: Int
}

@TLAModel struct Depot {
    struct Shelf: Hashable {
        var parcel: Parcel
        var full: Bool
    }

    private(set) var shelf = Shelf(parcel: Parcel(size: .small, stamps: 0), full: false)
    private(set) var sent: Set<Parcel> = []

    var needed: Int { shelf.parcel.size == .large ? 2 : 1 }

    @Action mutating func place(size: Size) throws {
        try #when(!shelf.full)
        shelf = Shelf(parcel: Parcel(size: size, stamps: 0), full: true)
    }

    @Action mutating func stamp() throws {
        try #when(shelf.full && shelf.parcel.stamps < needed)
        shelf.parcel.stamps += 1
    }

    @Action mutating func send() throws {
        try #when(shelf.full && shelf.parcel.stamps == needed)
        sent = sent.union([shelf.parcel])
        shelf.full = false
        shelf.parcel.stamps = 0
    }

    @Invariant var sentParcelsAreStamped: Bool { sent.allSatisfy { $0.stamps == ($0.size == .large ? 2 : 1) } }
    @Invariant var anEmptyShelfHasNoStamps: Bool { shelf.full || shelf.parcel.stamps == 0 }
}
