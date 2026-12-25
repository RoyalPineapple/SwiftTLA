import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct SeatedGuest {
    private(set) var seated = false

    @Action mutating func sit() { seated = true }
}

/// Keeps the ids of its copies in its own state: in a list of records, and as the values of a map.
@TLAModel
struct SeatingHost {
    /// A record that holds an id.
    struct Arrival: Hashable, Sendable, FormalCollectionElement {
        let id: MemberID<SeatedGuest>
        let table: Bool
    }

    @Owned private(set) var guests: [MemberID<SeatedGuest>: SeatedGuest] = [:]
    /// Arrivals in the order they came.
    private(set) var arrivals: [Arrival] = []
    /// Who sat at each table last.
    private(set) var lastAt: [Bool: MemberID<SeatedGuest>] = [:]

    @Action mutating func arrive(_ id: MemberID<SeatedGuest>) throws {
        try #when(guests[id] == nil)
        guests[id] = SeatedGuest()
        arrivals.append(Arrival(id: id, table: arrivals.isEmpty))
    }

    @Action mutating func seat(_ id: MemberID<SeatedGuest>) throws {
        try #when(guests[id] != nil && lastAt[true] != id)
        guests[id]?.sit()
        lastAt[true] = id
    }
}
