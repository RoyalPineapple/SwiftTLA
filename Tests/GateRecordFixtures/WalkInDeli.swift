import SwiftTLA
import SwiftTLAMacros

/// Not every regular comes in today. The promise reads its ids from state: whoever walks in eats, and whoever stays
/// home owes nothing. Each regular is at home, inside and hungry, or fed: 3 × 3 × 3 = 27 states.
@TLAModel
package struct WalkInDeli {
    package enum Customer: CaseIterable, Hashable, Sendable { case ann, bo, cy }

    private(set) package var inside: Set<Customer> = []
    private(set) package var fed: Set<Customer> = []

    @Action package mutating func walkIn(_ customer: Customer) throws {
        try #when(!inside.contains(customer) && !fed.contains(customer))
        inside.insert(customer)
    }

    @Fair(.each) @Action package mutating func serve(_ customer: Customer) throws {
        try #when(inside.contains(customer) && !fed.contains(customer))
        fed.insert(customer)
    }

    @Eventually package var everyoneWhoWalksInEats: [Customer: Bool] {
        Dictionary(uniqueKeysWithValues: inside.map { customer in (customer, fed.contains(customer)) })
    }
}

/// The same deli, where a hungry customer may give up and walk out. Walking out takes them back home, so the states
/// are the same 27; a customer who walked in and walked out was never fed inside.
@TLAModel
package struct WalkOutDeli {
    package enum Customer: CaseIterable, Hashable, Sendable { case ann, bo, cy }

    private(set) package var inside: Set<Customer> = []
    private(set) package var fed: Set<Customer> = []

    @Action package mutating func walkIn(_ customer: Customer) throws {
        try #when(!inside.contains(customer) && !fed.contains(customer))
        inside.insert(customer)
    }

    @Action package mutating func walkOut(_ customer: Customer) throws {
        try #when(inside.contains(customer) && !fed.contains(customer))
        inside.remove(customer)
    }

    @Fair(.each) @Action package mutating func serve(_ customer: Customer) throws {
        try #when(inside.contains(customer) && !fed.contains(customer))
        fed.insert(customer)
    }

    @Eventually package var everyoneWhoWalksInEats: [Customer: Bool] {
        Dictionary(uniqueKeysWithValues: inside.map { customer in (customer, fed.contains(customer)) })
    }
}
